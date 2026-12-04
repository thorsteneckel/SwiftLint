import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct URLSessionTimeoutBudgetRule: AnalyzerRule {
    var configuration = URLSessionTimeoutBudgetConfiguration()

    static let description = RuleDescription(
        identifier: "url_session_timeout_budget",
        name: "URL Session Timeout Budget",
        description: "Use a timeout within the budget configured for this network client",
        rationale: """
            Foundation distinguishes time waiting for additional data from elapsed time for an entire transfer.
            Under `client_budgets`, identify each client by its module-qualified type. Set `request_idle_seconds`,
            `resource_seconds`, or both. For example, an entry can specify `client: App.SearchClient`,
            `request_idle_seconds: 10` and `resource_seconds: 60`. Give long transfers and background clients
            their own budgets. Each setting is an upper bound in seconds.

            The analyzer checks explicit values on URLSessionConfiguration and URLRequest. It follows immutable
            local constants and standard TimeInterval arithmetic. Foundation has default timeouts when a
            setting is omitted.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "import Foundation\nstruct Client { let configuration = URLSessionConfiguration.default }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let budgets = configuration.clientBudgets.byClient
        guard !budgets.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let resolver = Resolver(path: path, arguments: compilerArguments, constants: visitor.constants)
        var owners = [AbsolutePosition: String]()
        return visitor.settings.compactMap { setting in
            guard let token = Self.owner(of: setting.token) else { return nil }
            let name: String
            if let cached = owners[token.position] {
                name = cached
            } else {
                guard let resolved = resolver.symbol(token, system: false) else { return nil }
                name = resolved.joined(separator: ".")
                owners[token.position] = name
            }
            guard let client = budgets[name], let kind = resolver.kind(of: setting),
                  let limit = kind == .resource ? client.resource : client.requestIdle,
                  let seconds = resolver.seconds(setting.value), seconds > limit else { return nil }
            let reason = "\(name) sets a \(kind.rawValue) timeout of \(seconds)s, above its \(limit)s budget"
            let location = Location(file: file, position: setting.value.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private static func owner(of token: TokenSyntax) -> TokenSyntax? {
        var parent = token.parent
        while let node = parent {
            if let ext = node.as(ExtensionDeclSyntax.self) {
                return ext.extendedType.as(IdentifierTypeSyntax.self)?.name ??
                    ext.extendedType.as(MemberTypeSyntax.self)?.name
            }
            if node.asProtocol((any DeclGroupSyntax).self) != nil {
                return node.asProtocol((any NamedDeclSyntax).self)?.name
            }
            parent = node.parent
        }
        return nil
    }
}

private extension URLSessionTimeoutBudgetRule {
    enum Kind: String {
        case idle = "request-idle"
        case resource = "resource"
    }

    struct Setting {
        let token: TokenSyntax
        let value: ExprSyntax
        let initializer: Bool
    }

    final class Visitor: SyntaxVisitor {
        var settings = [Setting]()
        var constants = FileLocalConstants()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard node.operator.is(AssignmentExprSyntax.self),
                  let name = node.leftOperand.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  ["timeoutIntervalForResource", "timeoutIntervalForRequest", "timeoutInterval"].contains(name.text)
            else { return }
            settings.append(Setting(token: name, value: node.rightOperand, initializer: false))
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            for argument in node.arguments {
                if let label = argument.label, label.text == "timeoutInterval" {
                    settings.append(Setting(token: label, value: argument.expression, initializer: true))
                }
            }
        }
    }

    struct Resolver {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func kind(of setting: Setting) -> Kind? {
            guard let parts = symbol(setting.token), parts.count == 3,
                  ["Foundation", "FoundationNetworking"].contains(parts[0]) else { return nil }
            if parts[1] == "URLSessionConfiguration", !setting.initializer {
                if parts[2] == "timeoutIntervalForResource" { return .resource }
                if parts[2] == "timeoutIntervalForRequest" { return .idle }
            }
            guard ["URLRequest", "NSMutableURLRequest", "NSURLRequest"].contains(parts[1]),
                  parts[2] == (setting.initializer ? "init(url:cachePolicy:timeoutInterval:)" : "timeoutInterval")
            else { return nil }
            return .idle
        }

        func seconds(_ expression: ExprSyntax) -> Double? {
            var remaining = 128
            return number(in: expression, remaining: &remaining)
        }

        private func number(in expression: ExprSyntax, remaining: inout Int) -> Double? {
            guard remaining > 0 else { return nil }
            remaining -= 1
            if let integer = expression.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue {
                return Double(integer)
            }
            if let literal = expression.as(FloatLiteralExprSyntax.self) {
                return Double(literal.literal.text.filter { $0 != "_" })
            }
            if let name = expression.as(DeclReferenceExprSyntax.self)?.baseName,
               let binding = constants.initializer(for: name, in: path, arguments: arguments) {
                return number(in: binding.expression, remaining: &remaining)
            }
            if let member = expression.as(MemberAccessExprSyntax.self)?.declName.baseName, member.text == "infinity",
               symbol(member) == ["Swift", "Double", "infinity"] { return .infinity }
            if let tuple = expression.as(TupleExprSyntax.self), let item = tuple.elements.onlyElement,
               item.label == nil, item.trailingComma == nil {
                return number(in: item.expression, remaining: &remaining)
            }
            guard let binary = expression.as(InfixOperatorExprSyntax.self) else { return nil }
            return arithmetic(binary, remaining: &remaining)
        }

        private func arithmetic(_ binary: InfixOperatorExprSyntax, remaining: inout Int) -> Double? {
            guard let operation = binary.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["+", "-", "*", "/"].contains(operation.text), let parts = symbol(operation),
                  parts == ["Swift", "Double", operation.text + "(_:_:)"],
                  let lhs = number(in: binary.leftOperand, remaining: &remaining),
                  let rhs = number(in: binary.rightOperand, remaining: &remaining) else { return nil }
            switch operation.text {
            case "+": return lhs + rhs
            case "-": return lhs - rhs
            case "*": return lhs * rhs
            default: return lhs / rhs
            }
        }

        func symbol(_ token: TokenSyntax, system: Bool = true) -> [String]? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments, requiringSystem: system)?.components
        }
    }
}
