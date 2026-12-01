import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(foldExpressions: true, optIn: true)
struct NoNestedTernaryRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "no_nested_ternary",
        name: "No Nested Ternary",
        description: "Avoid nesting ternary expressions in their result branches",
        kind: .style,
        nonTriggeringExamples: #examples([
            "let result = a ? b : c",
            "let result = (a ? b : c) ? d : e",
            "let result = a ? value(b ? c : d) : e",
            "let result = a ? [b ? c : d] : []",
            "let result = a ? (b ? c : d, e) : f",
            "let result = a ? { b ? c : d } : { e }",
            "let result = (a ? b : c) + (d ? e : f)",
            "let result = a ? (optional ?? fallback) : e",
            "let result = a ? user?.name : fallback",
            "let result = a ? \"b ? c : d\" : e",
            "let result = a ? (value: b ? c : d) : e".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let result = a ↓? b ? c : d : e",
            "let result = a ↓? b : c ? d : e",
            "let result = a ↓? (b ? c : d) : e",
            "let result = a ↓? b : ((c ? d : e))",
            "let result = a ↓? (b ? c : d) : (e ? f : g)",
            "let result = a ↓? b : c ↓? d : e ? f : g",
            "let result = a /* condition */ ↓? (b ? c : d) : e",
            """
            let result = a
                ↓? b
                : c ? d : e
            """,
        ])
    )
}

private extension NoNestedTernaryRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: TernaryExprSyntax) {
            if isTernary(node.thenExpression) || isTernary(node.elseExpression) {
                violations.append(node.questionMark.positionAfterSkippingLeadingTrivia)
            }
        }

        private func isTernary(_ expression: ExprSyntax) -> Bool {
            if expression.is(TernaryExprSyntax.self) {
                return true
            }
            guard let tuple = expression.as(TupleExprSyntax.self),
                  let element = tuple.elements.onlyElement,
                  element.label == nil, element.colon == nil, element.trailingComma == nil else {
                return false
            }
            return isTernary(element.expression)
        }
    }
}
