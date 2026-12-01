import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(foldExpressions: true, optIn: true)
struct NoNestedTernaryRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "no_nested_ternary",
        name: "No Nested Ternary",
        description: "Avoid nesting ternary expressions",
        rationale: """
            This rule checks the condition and result branches of a ternary expression for any nested ternary
            expression. The check is lexical: ternaries inside nested calls, collections, string interpolations,
            closures, and local functions count even when their execution is deferred. Separate ternaries without
            an enclosing ternary are not reported. Each containing ternary receives one violation regardless of
            its number of nested ternaries. No automatic correction is provided.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let result = a ? b : c",
            "let left = a ? b : c; let right = d ? e : f",
            "let values = [a ? b : c, d ? e : f]",
            "let first = { a ? b : c }; let result = d ? e : f",
            "let result = (a ? b : c) + (d ? e : f)",
            "let result = a ? (optional ?? fallback) : e",
            "let result = a ? user?.name : fallback",
            "let result = a ? \"b ? c : d\" : e",
            "let result = a ? #/b ? c : d/# : e",
        ]),
        triggeringExamples: #examples([
            "let result = (a ? b : c) ↓? d : e",
            "let result = ((a ? b : c)) ↓? d : e",
            "let result = ((a ? b : c) ↓? d : e) ↓? f : g",
            "let result = (a ? b : c) ↓? d : e ? f : g",
            "let result = (a /* note */ ? b : c) /* note */ ↓? d : e",
            "let result = (a ? b : c)\r\n    ↓? d : e",
            "let emoji = \"😀\"; let result = (a ? b : c) ↓? d : e".asExample(testWrappingInString: false),
            "let result = check(a ? b : c) ↓? d : e",
            "let result = (a ? b : c, d).0 ↓? e : f",
            "let result = { a ? b : c }() ↓? d : e",
            "let result = (a ? b : c) && flag ↓? d : e",
            "let result = a ↓? value(b ? c : d) : e",
            "let result = a ↓? [b ? c : d] : []",
            "let result = a ↓? (b ? c : d, e) : f",
            "let result = a ↓? { b ? c : d } : { e }",
            "let result = a ↓? \"\\(b ? c : d)\" : \"\"".asExample(testWrappingInString: false),
            "let result = a ↓? f(b ? c : d, e ? f : g) : h",
            "let result = a ↓? { func value() -> Bool { b ? c : d }; return value() } : false",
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
        private var containsNestedTernary: [Bool] = []

        override func visit(_: TernaryExprSyntax) -> SyntaxVisitorContinueKind {
            containsNestedTernary.append(false)
            return .visitChildren
        }

        override func visitPost(_ node: TernaryExprSyntax) {
            if containsNestedTernary.removeLast() {
                violations.append(node.questionMark.positionAfterSkippingLeadingTrivia)
            }
            if !containsNestedTernary.isEmpty {
                containsNestedTernary[containsNestedTernary.count - 1] = true
            }
        }
    }
}
