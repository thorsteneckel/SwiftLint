import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct InconsistentOptionalConditionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    private static let prefix = "struct User { let active: Bool; let verified: Bool }\n"

    static let description = RuleDescription(
        identifier: "inconsistent_optional_condition",
        name: "Inconsistent Optional Condition",
        description: "Avoid force-unwrapping an optional on the nil path of an optional-chain condition",
        rationale: """
            For example, `user?.active != true` succeeds when `user` is nil. A following
            `&& user!.verified` then evaluates the forced unwrap. The analyzer follows the
            standard Swift short-circuit operators for an immutable function parameter, its local `let` aliases,
            or a local optional explicitly initialized to nil. Typed aliases and other local initializers are not
            followed. A local nil initialization is considered only after preceding nil initializations.
            It considers a function's entry condition or return expression and continues
            past a guard only when that guard also succeeds with a nil argument.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            (prefix + "func check(_ user: User?) -> Bool { user?.active == true && user!.verified }").asExample(),
            (prefix + "func check(_ user: User?) -> Bool { let u = user; return u?.active == true && u!.verified }")
                .asExample(),
        ],
        triggeringExamples: [
            (prefix + "func check(_ user: User?) -> Bool { user?.active != true && user↓!.verified }").asExample(),
            (prefix + "func check(_ user: User?) -> Bool { let u = user; return u?.active != true && u↓!.verified }")
                .asExample(),
            (prefix + "func check(_ user: User?) -> Bool { let u = user; return u?.active == true || u↓!.verified }")
                .asExample(),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.functions.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        var positions = Set<AbsolutePosition>()
        for function in visitor.functions {
            for parameter in function.signature.parameterClause.parameters where parameter.attributes.isEmpty {
                guard !parameter.type.is(AttributedTypeSyntax.self) else { continue }
                let flow = NilPath(name: parameter.secondName ?? parameter.firstName, path: path,
                                   arguments: compilerArguments, types: types)
                flow.check(function.body)
                positions.formUnion(flow.positions)
            }
            if let body = function.body {
                let items = Array(body.statements)
                for (index, item) in items.enumerated() {
                    // Only a preceding nil initialization is known to complete without altering control flow.
                    guard let declaration = item.item.as(VariableDeclSyntax.self),
                          let name = declaration.nilLocalName else { break }
                    let flow = NilPath(name: name, path: path, arguments: compilerArguments, types: types)
                    flow.check(items.dropFirst(index + 1))
                    positions.formUnion(flow.positions)
                }
            }
        }
        return positions.sorted().map {
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: $0))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var functions = [FunctionDeclSyntax]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            guard let body = node.body, body.tokens(viewMode: .sourceAccurate).contains(where: {
                $0.tokenKind == .postfixQuestionMark
            }), body.tokens(viewMode: .sourceAccurate).contains(where: { $0.tokenKind == .exclamationMark })
            else { return }
            functions.append(node)
        }
    }
}

private final class NilPath {
    private enum Value: Equatable {
        case absent, boolean(Bool), unknown
    }

    private var sources: Set<Int>
    private var sourceNames: Set<String>
    let path: URL
    let arguments: [String]
    let types: SourceKitExpressionTypes
    private var sawChain = false
    private(set) var positions = Set<AbsolutePosition>()

    init(name: TokenSyntax, path: URL, arguments: [String], types: SourceKitExpressionTypes) {
        self.sources = [name.positionAfterSkippingLeadingTrivia.utf8Offset]
        self.sourceNames = [name.unescapedIdentifier]
        self.path = path
        self.arguments = arguments
        self.types = types
    }

    func check(_ body: CodeBlockSyntax?) {
        guard let body else { return }
        check(body.statements)
    }

    func check(_ statements: some Collection<CodeBlockItemSyntax>) {
        for statement in statements {
            let item = statement.item
            sawChain = false
            if let declaration = item.as(VariableDeclSyntax.self) {
                guard addAlias(declaration) else { return }
            } else if let statement = item.as(GuardStmtSyntax.self) {
                guard passes(statement.conditions) else { return }
            } else if let statement = item.as(IfExprSyntax.self) {
                _ = passes(statement.conditions)
                return
            } else {
                if let expression = item.as(ReturnStmtSyntax.self)?.expression ?? item.as(ExprSyntax.self) {
                    _ = value(of: expression, mayReport: false)
                } else if let statement = item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self) {
                    _ = passes(statement.conditions)
                }
                return
            }
        }
    }

    private func passes(_ conditions: ConditionElementListSyntax) -> Bool {
        for condition in conditions {
            sawChain = false
            guard let expression = condition.condition.as(ExprSyntax.self),
                  value(of: expression, mayReport: false) == .boolean(true) else { return false }
        }
        return true
    }

    private func value(of expression: ExprSyntax, mayReport: Bool) -> Value {
        if let infix = expression.as(InfixOperatorExprSyntax.self) {
            return binary(infix, mayReport: mayReport)
        }
        if let tuple = expression.as(TupleExprSyntax.self), let element = tuple.elements.onlyElement,
           element.label == nil, element.trailingComma == nil {
            return value(of: element.expression, mayReport: mayReport)
        }
        if let prefix = expression.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "!",
           standard(prefix.operator, named: "!(_:)"),
           case let .boolean(result) = value(of: prefix.expression, mayReport: mayReport) {
            return .boolean(!result)
        }
        if let literal = expression.as(BooleanLiteralExprSyntax.self), types[expression] == "Swift.Bool" {
            return .boolean(literal.literal.tokenKind == .keyword(.true))
        }
        if expression.is(NilLiteralExprSyntax.self) {
            let type = types[expression]
            return type?.hasPrefix("Swift.Optional<") == true || type == "Swift._OptionalNilComparisonType"
                ? .absent : .unknown
        }
        if isSource(expression) {
            return .absent
        }
        var receiver = expression.as(FunctionCallExprSyntax.self)?.calledExpression ?? expression
        while let member = receiver.as(MemberAccessExprSyntax.self), let base = member.base {
            receiver = base
        }
        if let chain = receiver.as(OptionalChainingExprSyntax.self), isSource(chain.expression) {
            sawChain = true
            return .absent
        }
        if mayReport, sawChain, let force = receiver.as(ForceUnwrapExprSyntax.self), isSource(force.expression) {
            positions.insert(force.exclamationMark.positionAfterSkippingLeadingTrivia)
        }
        return .unknown
    }

    private func binary(_ node: InfixOperatorExprSyntax, mayReport: Bool) -> Value {
        guard let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              ["&&", "||", "==", "!=", "??"].contains(token.text), standard(token, named: token.text + "(_:_:)"),
              types[node] == "Swift.Bool" else { return .unknown }
        let left = value(of: node.leftOperand, mayReport: mayReport)
        switch token.text {
        case "&&", "||":
            guard case let .boolean(result) = left else { return .unknown }
            return result == (token.text == "&&") ? value(of: node.rightOperand, mayReport: true) : left
        case "??":
            return left == .absent ? value(of: node.rightOperand, mayReport: mayReport) : left
        default:
            let right = value(of: node.rightOperand, mayReport: mayReport)
            guard left != .unknown, right != .unknown else { return .unknown }
            return .boolean((left == right) == (token.text == "=="))
        }
    }

    private func standard(_ token: TokenSyntax, named name: String) -> Bool {
        token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: arguments)
    }

    private func addAlias(_ declaration: VariableDeclSyntax) -> Bool {
        guard declaration.bindingSpecifier.tokenKind == .keyword(.let), declaration.attributes.isEmpty,
              declaration.modifiers.isEmpty, let binding = declaration.bindings.onlyElement,
              binding.typeAnnotation == nil, binding.accessorBlock == nil,
              let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
              let initializer = binding.initializer?.value, isSource(initializer) else { return false }
        sources.insert(pattern.identifier.positionAfterSkippingLeadingTrivia.utf8Offset)
        sourceNames.insert(pattern.identifier.unescapedIdentifier)
        return true
    }

    private func isSource(_ expression: ExprSyntax) -> Bool {
        guard let name = expression.as(DeclReferenceExprSyntax.self)?.baseName,
              sourceNames.contains(name.unescapedIdentifier),
              types[expression]?.hasPrefix("Swift.Optional<") == true else { return false }
        let offset = ByteCount(name.positionAfterSkippingLeadingTrivia.utf8Offset)
        let request = Request.cursorInfoWithoutSymbolGraph(file: path.filepath, offset: offset, arguments: arguments)
        guard let info = try? request.sendIfNotDisabled(), let file = info["key.filepath"] as? String,
              let declaredAt = info["key.offset"] as? Int64 else { return false }
        return path.matchesSourceKitFilePath(file) &&
            sources.contains(Int(declaredAt))
    }
}

private extension VariableDeclSyntax {
    var nilLocalName: TokenSyntax? {
        guard bindingSpecifier.tokenKind == .keyword(.let), attributes.isEmpty, modifiers.isEmpty,
              let binding = bindings.onlyElement, binding.accessorBlock == nil,
              binding.typeAnnotation?.type.is(OptionalTypeSyntax.self) == true,
              binding.initializer?.value.is(NilLiteralExprSyntax.self) == true else { return nil }
        return binding.pattern.as(IdentifierPatternSyntax.self)?.identifier
    }
}

private extension TokenSyntax {
    var unescapedIdentifier: String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
    }
}
