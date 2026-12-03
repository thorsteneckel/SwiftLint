import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct CompoundExpectConjunctionRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "compound_expect_conjunction",
        name: "Compound Expect Conjunction",
        description: "Review a top-level conjunction in an expect macro argument",
        rationale: """
            This optional advisory reports an unqualified `#expect` macro whose first unlabeled argument is a
            well-formed outer expression sequence containing a written `&&` operator. It reports once per macro,
            including in syntactically present conditional-compilation branches. Parenthesized expressions and
            function arguments are not traversed for this check. Other macros, `#require`, labeled first arguments,
            trailing closures, malformed macros, and macros inside another macro are excluded.

            The rule recognizes source spelling only: it does not resolve the macro or operator, infer side effects,
            or establish that the operands are independent. In particular, short-circuit evaluation can protect the
            right operand from an invalid access, and an overloaded operator may behave differently. Splitting an
            expectation may change behavior or require a different control flow. No automatic correction is offered.
            `discouraged_assert` checks a different assertion form, and `duplicate_test_literal_argument` compares
            literal spellings in test argument arrays.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "#expect(a)",
            "#expect(a || b)",
            "#expect((a && b))",
            "#expect(check(a && b))",
            "#require(a && b)",
            "#expect(throws: Error.self) { try work() }",
            "#other(#expect(a && b))",
            "let text = \"#expect(a && b)\"",
            "#expect(a && )".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "↓#expect(a && b)",
            "↓#expect(a && b && c)",
            "↓#expect(a || b && c)",
            "↓#expect(indices.contains(i) && array[i] == 1)",
            "↓#expect(a /* explanation */ && b, \"details\")",
        ])
    )
}

private extension CompoundExpectConjunctionRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: MacroExpansionExprSyntax) {
            guard !node.hasError, node.moduleSelector == nil, node.macroName.text == "expect",
                  node.genericArgumentClause == nil, node.leftParen?.presence == .present,
                  node.rightParen?.presence == .present, node.trailingClosure == nil,
                  node.additionalTrailingClosures.isEmpty, !isInsideMacro(node),
                  let argument = node.arguments.first, argument.label == nil,
                  let sequence = argument.expression.as(SequenceExprSyntax.self),
                  sequence.elements.contains(where: isConjunction) else { return }
            violations.append(node.positionAfterSkippingLeadingTrivia)
        }

        private func isConjunction(_ element: ExprSyntax) -> Bool {
            element.as(BinaryOperatorExprSyntax.self)?.operator.text == "&&"
        }

        private func isInsideMacro(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
