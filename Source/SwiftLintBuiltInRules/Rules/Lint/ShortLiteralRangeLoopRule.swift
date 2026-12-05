import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ShortLiteralRangeLoopRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "short_literal_range_loop",
        name: "Short Literal Range Loop",
        description: "Review loops written with the literal ranges `0..<0` or `0..<1`",
        rationale: """
            A project may choose to review loops whose complete sequence is written as `0..<0` or `0..<1`.
            This optional advisory recognizes only those exact decimal literal and operator spellings, including
            whitespace between tokens. It skips malformed loops, comments within the sequence, parenthesized or
            compound sequences, and macro or attributed contexts. It does not evaluate conditions or loop bodies.

            Swift operators can be overloaded, so the written range does not establish which operator is called,
            the resulting sequence, or the number of iterations. This is a review hint, not a claim that the loop
            is incorrect or removable. No automatic correction is offered.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "for index in 0..<2 { print(index) }",
            "for index in 0...1 { print(index) }",
            "for index in 0..<limit { print(index) }",
            "for index in lower..<1 { print(index) }",
            "for index in 0 ..< -1 { print(index) }",
            "for index in (0..<1) { print(index) }",
            "for index in 00..<1 { print(index) }",
            "for index in 0..<0x1 { print(index) }",
            "for index in 0 /* note */ ..<1 { print(index) }",
            "let range = 0..<0",
            "for index in 0..<1 {".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "for index in ↓0..<0 { print(index) }",
            "for index in ↓0..<1 { print(index) }",
            "for _ in ↓0 ..< 1 { break }",
            "for index in ↓0..<1 where index == 0 { continue }",
            "outer: for _ in ↓0..<0 { break outer }",
            "#if DEBUG\nfor _ in ↓0..<0 {}\n#else\nfor _ in ↓0..<1 {}\n#endif",
            "let emoji = \"😀\"; for _ in ↓0..<1 {}".asExample(testWrappingInString: false),
        ])
    )
}

private extension ShortLiteralRangeLoopRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ForStmtSyntax) {
            guard !node.hasError, !hasExcludedAncestor(node),
                  let sequence = node.sequence.as(SequenceExprSyntax.self), sequence.elements.count == 3,
                  let lower = sequence.elements.first?.as(IntegerLiteralExprSyntax.self),
                  let upper = sequence.elements.last?.as(IntegerLiteralExprSyntax.self),
                  let operation = sequence.elements[sequence.elements.index(after: sequence.elements.startIndex)]
                      .as(BinaryOperatorExprSyntax.self),
                  lower.literal.text == "0", ["0", "1"].contains(upper.literal.text),
                  operation.operator.text == "..<",
                  !lower.literal.trailingTrivia.containsComments,
                  !operation.operator.leadingTrivia.containsComments,
                  !operation.operator.trailingTrivia.containsComments,
                  !upper.literal.leadingTrivia.containsComments else { return }
            violations.append(lower.positionAfterSkippingLeadingTrivia)
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) {
                    return true
                }
                if let declaration = current.asProtocol((any WithAttributesSyntax).self),
                   !declaration.attributes.isEmpty {
                    return true
                }
                if let closure = current.as(ClosureExprSyntax.self),
                   let signature = closure.signature, !signature.attributes.isEmpty {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
