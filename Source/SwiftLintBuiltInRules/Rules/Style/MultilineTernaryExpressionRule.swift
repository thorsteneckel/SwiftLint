import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(foldExpressions: true, optIn: true)
struct MultilineTernaryExpressionRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "multiline_ternary_expression",
        name: "Multiline Ternary Expression",
        description: "Review physically multiline ternary expressions",
        rationale: """
            This optional project-style advisory reports each syntactically valid folded ternary expression whose
            written source, from the first condition token through the last result token, contains a physical CR or
            LF. The finding is on its `?` token. Newlines in comments, multiline strings, nested closures and other
            expressions inside that range count. Leading and trailing trivia outside the expression do not count.
            Nested ternaries are checked independently, so both an outer and inner ternary can be reported.

            This is a physical layout policy, not a judgment that a ternary is incorrect or that another expression
            is equivalent. Expression folding uses SwiftLint's standard operator table; unresolved or unsupported
            operator contexts may not produce a folded ternary. Conditional-compilation branches are inspected as
            written and macro output is not expanded. Projects or formatters may intentionally use multiline
            ternaries. The rule does not resolve types and offers no automatic correction or conversion.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let result = ready ? left : right",
            "let result =\n    ready ? left : right\n",
            "let result = ready ? \"first\\nsecond\" : other",
            "let result = ready ? (inner ? a : b) : c",
            "let text = \"ready ? left : right\"",
            "// ready ? left : right",
            "let result = ready ? left :".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let result = ready ↓?\n    left : right",
            "let result = ready\n    ↓? left : right",
            "let result = ready ↓? left\n    : right",
            "let result = ready /*\n note */ ↓? left : right",
            "let result = outer ↓? (inner\n    ↓? a : b) : c",
            "let emoji = \"😀\"; let result = ready ↓?\n    left : right".asExample(testWrappingInString: false),
        ])
    )
}

private extension MultilineTernaryExpressionRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)

        override func visitPost(_ node: TernaryExprSyntax) {
            guard !node.hasError, node.questionMark.presence == .present, node.colon.presence == .present else {
                return
            }
            let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = node.endPositionBeforeTrailingTrivia.utf8Offset
            guard start >= 0, start <= end, end <= bytes.count,
                  bytes[start..<end].contains(where: { $0 == 10 || $0 == 13 }) else { return }
            violations.append(node.questionMark.positionAfterSkippingLeadingTrivia)
        }
    }
}
