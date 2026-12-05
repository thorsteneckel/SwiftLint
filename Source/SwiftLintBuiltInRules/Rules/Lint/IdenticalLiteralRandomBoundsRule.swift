import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct IdenticalLiteralRandomBoundsRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "identical_literal_random_bounds",
        name: "Identical Literal Random Bounds",
        description: "Review a written Int.random call with identical literal closed-range bounds",
        rationale: """
            This optional advisory recognizes only an unqualified written `Int.random(in: n...n)` call with one
            argument and byte-identical, nonnegative decimal integer literals. Zero is written as `0`; other
            literals have no leading zero, separator, radix prefix, sign, or parentheses. Whitespace around the
            operator is allowed. Other types, dynamic bounds, half-open ranges, additional arguments including
            `using:`, trailing commas or closures, malformed calls, and macro or attributed contexts are skipped.
            Comments in any token trivia of the call also cause a skip; depending on parser attachment, this can
            include a comment immediately before or after it. Conditional-compilation branches are inspected as
            written.

            This is a syntactic review hint. The names `Int` and `random`, the integer literal types, and `...`
            are not resolved; custom declarations and overloaded operators can change their meaning. The rule
            does not prove that the result is deterministic, that a literal fits a type, or that removing or
            replacing a call preserves behavior. A generator may change state even when a result is fixed. No
            automatic correction is provided. `legacy_random` checks legacy APIs, while `no_magic_numbers` is a
            separate policy for numeric literals.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "Int.random(in: 0...1)",
            "Int.random(in: 0..<0)",
            "Int.random(in: -1 ... -1)",
            "Int.random(in: 0x1...0x1)",
            "Int.random(in: 1_000...1_000)",
            "Int.random(in: 01...01)",
            "Int.random(in: (1...1))",
            "Int.random(in: 1...1, using: &generator)",
            "Swift.Int.random(in: 1...1)",
            "Int.random(in: 1 /* note */ ... 1)",
            "@MainActor func f() { _ = Int.random(in: 1...1) }",
            "#example(Int.random(in: 1...1))",
        ]),
        triggeringExamples: #examples([
            "let value = ↓Int.random(in: 0...0)",
            "let value = ↓Int.random(in: 12 ... 12)",
            "#if DEBUG\nlet value = ↓Int.random(in: 1...1)\n#endif",
        ])
    )
}

private extension IdenticalLiteralRandomBoundsRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, !hasExcludedAncestor(node),
                  node.leftParen?.presence == .present, node.rightParen?.presence == .present,
                  node.trailingClosure == nil, node.additionalTrailingClosures.isEmpty,
                  let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "random", member.declName.argumentNames == nil,
                  let base = member.base?.as(DeclReferenceExprSyntax.self),
                  base.baseName.text == "Int", base.argumentNames == nil,
                  let argument = node.arguments.onlyElement, argument.label?.text == "in",
                  argument.colon?.presence == .present, argument.trailingComma == nil,
                  let range = argument.expression.as(SequenceExprSyntax.self), range.elements.count == 3,
                  let lower = range.elements.first?.as(IntegerLiteralExprSyntax.self),
                  let upper = range.elements.last?.as(IntegerLiteralExprSyntax.self),
                  let operation = range.elements[range.elements.index(after: range.elements.startIndex)]
                    .as(BinaryOperatorExprSyntax.self), operation.operator.text == "...",
                  lower.literal.presence == .present, upper.literal.presence == .present,
                  lower.literal.text == upper.literal.text, isPlainDecimal(lower.literal.text),
                  !containsComment(node) else { return }
            violations.append(base.positionAfterSkippingLeadingTrivia)
        }

        private func isPlainDecimal(_ text: String) -> Bool {
            let bytes = text.utf8
            guard let first = bytes.first else { return false }
            if first == 48 {
                return bytes.count == 1
            }
            return (49...57).contains(first) && bytes.dropFirst().allSatisfy { (48...57).contains($0) }
        }

        private func containsComment(_ node: some SyntaxProtocol) -> Bool {
            node.tokens(viewMode: .sourceAccurate).contains { token in
                token.leadingTrivia.containsComments || token.trailingTrivia.containsComments
            }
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
