import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct CompactLiteralRangeSpacingRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "compact_literal_range_spacing",
        name: "Compact Literal Range Spacing",
        description: "Review spaced range operators between integer literals",
        rationale: """
            This optional project style reports a written `...` or `..<` between two direct integer literals when
            exactly one ASCII space appears on each side. Compact spelling is left alone. Comments, line breaks,
            tabs, other spacing, negative or complex operands, one-sided forms, selected expressions with syntax
            errors, macros, and attributed contexts are outside this narrow check. Conditional-compilation branches
            and string-interpolation expressions are inspected as written. The rule reports once per selected
            expression and does not change source code.

            The check concerns spelling only: it does not resolve the operator, its overload, or operand types,
            and it does not establish semantic equivalence of a change. Some formatters or project profiles prefer
            spaces around range operators; coordinate this advisory with their configuration. The existing
            `operator_usage_whitespace` rule allows both compact and evenly spaced forms by default and can report
            excessive spacing separately. If its `allowed_no_space_operators` configuration excludes these range
            operators, the two rules can require conflicting layouts. No automatic correction is offered.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let range = 1...3",
            "let range = 1..<3",
            "let range = 1  ...  3",
            "let range = 1 /* note */ ... 3",
            "let range = 1\n    ... 3",
            "let range = -1 ... 3",
            "let range = 1 ... limit",
            "let range = 1...",
            "let range = ...3",
            "let range = 1 ... 2 + 3",
            "let text = \"1 ... 3\"",
            "@MainActor func f() { let range = 1 ... 3 }",
            "#example(1 ... 3)",
        ]),
        triggeringExamples: #examples([
            "let range = 1 ↓... 3",
            "let range = 1 ↓..< 3",
            "let range = 0x1 ↓... 0xA",
            "let range = 1_000 ↓..< 2_000",
        ])
    )
}

private extension CompactLiteralRangeSpacingRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)

        override func visitPost(_ node: SequenceExprSyntax) {
            guard !node.hasError, !hasExcludedAncestor(node), node.elements.count == 3,
                  let lower = node.elements.first?.as(IntegerLiteralExprSyntax.self),
                  let upper = node.elements.last?.as(IntegerLiteralExprSyntax.self),
                  let operation = node.elements[node.elements.index(after: node.elements.startIndex)]
                      .as(BinaryOperatorExprSyntax.self),
                  lower.literal.presence == .present, upper.literal.presence == .present,
                  operation.operator.presence == .present, ["...", "..<"].contains(operation.operator.text) else {
                return
            }
            let lowerEnd = lower.endPositionBeforeTrailingTrivia.utf8Offset
            let operatorStart = operation.operator.positionAfterSkippingLeadingTrivia.utf8Offset
            let operatorEnd = operation.operator.endPositionBeforeTrailingTrivia.utf8Offset
            let upperStart = upper.positionAfterSkippingLeadingTrivia.utf8Offset
            guard lowerEnd >= 0, operatorStart == lowerEnd + 1, upperStart == operatorEnd + 1,
                  operatorEnd < bytes.count, upperStart <= bytes.count,
                  bytes[lowerEnd] == 32, bytes[operatorEnd] == 32 else { return }
            violations.append(operation.operator.positionAfterSkippingLeadingTrivia)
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
