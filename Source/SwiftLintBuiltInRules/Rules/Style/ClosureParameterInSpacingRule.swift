import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ClosureParameterInSpacingRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "closure_parameter_in_spacing",
        name: "Closure Parameter In Spacing",
        description: "Review extra spaces before in after a simple closure parameter",
        rationale: """
            A project may prefer one space before `in` in a closure signature. This optional advisory checks only
            a single untyped shorthand parameter, named or `_`, when it and the opening brace are on one line and
            at least two ASCII spaces precede `in`. Captures, attributes, effects, return types, typed or
            multiple parameters, comments, tabs, line breaks, malformed closures, and macro contexts are outside
            this narrow check.
            The rule offers no automatic correction. Coordinate it with the project's formatter and any broader
            keyword-spacing policy, which may overlap this check.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let f = { value in value }",
            "let f = { _ in 0 }",
            "let f = { value\tin value }",
            "let f = { value\n    in value }",
            "let f = {\n    value  in value }",
            "let f = { value /* comment */  in value }",
            "let f = { /* comment */ value  in value }",
            "let f = { (value: Int)  in value }",
            "let f = { first, second  in first }",
            "let f = { [weak owner] value  in value }",
            "let f = { value  -> Int in value }",
            "let f = { value  in value",
            "let f = { $0 + 1 }",
            "#example({ value  in value })",
        ]),
        triggeringExamples: #examples([
            "let f = { value ↓ in value }",
            "let f = { _ ↓ in 0 }",
            "let f = { value ↓  in value }",
            "let f = { `class` ↓ in `class` }",
            "#if DEBUG\nlet f = { value ↓ in value }\n#else\nlet g = { item ↓ in item }\n#endif",
            "let emoji = \"😀\"; let f = { value ↓ in value }".asExample(testWrappingInString: false),
        ])
    )
}

private extension ClosureParameterInSpacingRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)

        override func visitPost(_ node: ClosureExprSyntax) {
            guard !node.hasError, !isInsideMacroOrAttribute(node), node.leftBrace.presence == .present,
                  let signature = node.signature, signature.attributes.isEmpty, signature.capture == nil,
                  signature.effectSpecifiers == nil, signature.returnClause == nil,
                  signature.inKeyword.presence == .present,
                  let parameters = signature.parameterClause?.as(ClosureShorthandParameterListSyntax.self),
                  parameters.count == 1, let parameter = parameters.first, parameter.trailingComma == nil,
                  parameter.name.presence == .present else { return }
            switch parameter.name.tokenKind {
            case .identifier, .wildcard:
                break
            default:
                return
            }

            let braceEnd = node.leftBrace.endPositionBeforeTrailingTrivia.utf8Offset
            let parameterStart = parameter.name.positionAfterSkippingLeadingTrivia.utf8Offset
            let parameterEnd = parameter.name.endPositionBeforeTrailingTrivia.utf8Offset
            let inStart = signature.inKeyword.positionAfterSkippingLeadingTrivia.utf8Offset
            guard braceEnd >= 0, braceEnd <= parameterStart, parameterStart <= parameterEnd,
                  parameterEnd <= inStart, inStart <= bytes.count,
                  bytes[braceEnd..<parameterStart].allSatisfy({ $0 == 32 || $0 == 9 }),
                  inStart - parameterEnd >= 2, bytes[parameterEnd..<inStart].allSatisfy({ $0 == 32 }) else { return }
            violations.append(AbsolutePosition(utf8Offset: parameterEnd + 1))
        }

        private func isInsideMacroOrAttribute(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
