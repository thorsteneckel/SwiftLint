import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct RequiredEnvironmentValueRule: AnalyzerRule {
    var configuration = RequiredEnvironmentValueConfiguration()

    static let description = RuleDescription(
        identifier: "required_environment_value",
        name: "Required Environment Value",
        description: "Handle missing required environment variables explicitly",
        rationale: """
            Configure the names required by a configuration adapter under `required_keys`. Force-unwrapping
            a missing entry terminates the process. Substituting an empty string silently can conflate an
            absent entry with one explicitly set to the empty string. Handle absence at the configuration
            boundary, for example by throwing a configuration error that identifies the key.

            The rule resolves Foundation's process environment and POSIX getenv. It reports force unwraps
            and literal empty defaults. Optional lookups and other explicitly chosen fallbacks are allowed.
            Diagnostics contain the configured key name only.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            """
            import Foundation
            let host = ProcessInfo.processInfo.environment["APP_HOST"]
            """.asExample(configuration: ["required_keys": ["APP_HOST"]]),
        ],
        triggeringExamples: [
            """
            import Foundation
            let host = ProcessInfo.processInfo.environment["APP_HOST"]↓!
            """.asExample(configuration: ["required_keys": ["APP_HOST"]]),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.requiredKeys.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let resolver = Resolver(path: path, arguments: compilerArguments, constants: visitor.constants)
        return visitor.uses.compactMap { use in
            guard let name = resolver.key(for: use), configuration.requiredKeys.contains(name) else { return nil }
            let location = Location(file: file, position: use.position)
            let reason = "Handle a missing value for the required variable '\(name)'"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private extension RequiredEnvironmentValueRule {
    enum Use {
        case forced(ForceUnwrapExprSyntax)
        case coalesced(InfixOperatorExprSyntax, TokenSyntax)
        case defaulted(SubscriptCallExprSyntax)

        var position: AbsolutePosition {
            switch self {
            case let .forced(node): node.exclamationMark.positionAfterSkippingLeadingTrivia
            case let .coalesced(_, token): token.positionAfterSkippingLeadingTrivia
            case let .defaulted(node): node.leftSquare.positionAfterSkippingLeadingTrivia
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var uses = [Use]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: ForceUnwrapExprSyntax) {
            uses.append(.forced(node))
        }

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            if let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "??" {
                uses.append(.coalesced(node, token))
            }
        }

        override func visitPost(_ node: SubscriptCallExprSyntax) {
            if node.arguments.last?.label?.text == "default" {
                uses.append(.defaulted(node))
            }
        }
    }

    struct Resolver {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func key(for use: Use) -> String? {
            switch use {
            case let .forced(node):
                return lookup(node.expression)
            case let .coalesced(node, token):
                guard literal(node.rightOperand)?.isEmpty == true,
                      resolved(token) == ["Swift", "??(_:_:)"] else { return nil }
                return lookup(node.leftOperand)
            case let .defaulted(node):
                guard let fallback = node.arguments.last,
                      literal(fallback.expression)?.isEmpty == true else { return nil }
                return dictionaryKey(node, method: "subscript(_:default:)")
            }
        }

        private func lookup(_ expression: ExprSyntax) -> String? {
            guard let value = immutable(expression) else { return nil }
            if let subscriptCall = value.as(SubscriptCallExprSyntax.self) {
                return dictionaryKey(subscriptCall, method: "subscript(_:)")
            }
            guard let call = value.as(FunctionCallExprSyntax.self), let item = call.arguments.onlyElement,
                  item.label == nil, let name = call.calledExpression.lastToken(viewMode: .sourceAccurate),
                  name.text == "getenv" else { return nil }
            let query = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            guard let info = try? query.sendIfNotDisabled(), info["key.is_system"]?.isEqualTo(true) == true,
                  info["key.usr"] as? String == "c:@F@getenv" else { return nil }
            return literal(item.expression)
        }

        private func dictionaryKey(_ node: SubscriptCallExprSyntax, method: String) -> String? {
            guard let item = node.arguments.first, item.label == nil,
                  let member = immutable(node.calledExpression)?.as(MemberAccessExprSyntax.self),
                  let environment = member.declName.lastToken(viewMode: .sourceAccurate),
                  environment.text == "environment", let symbol = resolved(environment),
                  symbol == ["Foundation", "ProcessInfo", "environment"] ||
                    symbol == ["FoundationEssentials", "ProcessInfo", "environment"],
                  resolved(node.leftSquare) == ["Swift", "Dictionary", method] else { return nil }
            return literal(item.expression)
        }

        private func literal(_ expression: ExprSyntax) -> String? {
            immutable(expression)?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        }

        private func immutable(_ expression: ExprSyntax) -> ExprSyntax? {
            var visited = Set<Int>()
            return constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
        }

        private func resolved(_ token: TokenSyntax) -> [String]? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments, requiringSystem: true)?.components
        }
    }
}
