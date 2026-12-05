import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct MixedOperatorRangeBoundaryRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "mixed_operator_range_boundary",
        name: "Mixed Operator Range Boundary",
        description: "Review written range expressions mixed with an arithmetic operator",
        rationale: """
            This optional advisory reports an unfolded five-element sequence containing exactly three simple written
            unqualified names or numeric literals, one `...` or `..<` operator and one `+`, `-`, `*` or `/` operator.
            The operators may appear in either order. The finding identifies the range token and asks for manual
            review of the written grouping; it does not determine where parentheses should be placed.

            This syntax-only check does not resolve precedence, overloads, types, values or behavior. It skips longer
            chains, complex or parenthesized operands, prefix operators, other operator spellings, conditional
            compilation, macro and attribute arguments, strings, regexes, malformed syntax and ordinary comments
            inside the checked sequence. Valid SwiftLint line commands inside the sequence use normal directive
            handling. Comments outside the first and last tokens do not automatically exclude the expression.
            Simple sequences can occur in an enclosing call, array or subscript. No automatic correction is provided,
            and the narrow syntax scope does not establish complete parity with another linter.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let x = 0..<n",
            "let x = 0..<(n - 1)",
            "let x = (start + 1)..<end",
            "let x = 0..<n /* explanation */ - 1",
        ]),
        triggeringExamples: #examples([
            "let x = 0↓..<n - 1",
            "let x = start + 1↓..<end",
        ])
    )
}

private extension MixedOperatorRangeBoundaryRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: SequenceExprSyntax) {
            let elements = Array(node.elements)
            guard !node.hasError, elements.count == 5, !hasExcludedAncestor(node),
                  isSimpleOperand(elements[0]), isSimpleOperand(elements[2]), isSimpleOperand(elements[4]),
                  let first = elements[1].as(BinaryOperatorExprSyntax.self),
                  let second = elements[3].as(BinaryOperatorExprSyntax.self),
                  let range = rangeOperator(first.operator, second.operator),
                  !containsIntentionalComment(node) else { return }
            violations.append(range.positionAfterSkippingLeadingTrivia)
        }

        private func isSimpleOperand(_ expression: ExprSyntax) -> Bool {
            if let reference = expression.as(DeclReferenceExprSyntax.self) {
                guard reference.moduleSelector == nil, reference.argumentNames == nil else { return false }
                if case .identifier = reference.baseName.tokenKind {
                    return true
                }
                return false
            }
            return expression.is(IntegerLiteralExprSyntax.self) || expression.is(FloatLiteralExprSyntax.self)
        }

        private func rangeOperator(_ first: TokenSyntax, _ second: TokenSyntax) -> TokenSyntax? {
            let ranges = ["...", "..<"]
            let arithmetic = ["+", "-", "*", "/"]
            if ranges.contains(first.text), arithmetic.contains(second.text) {
                return first
            }
            if arithmetic.contains(first.text), ranges.contains(second.text) {
                return second
            }
            return nil
        }

        private func containsIntentionalComment(_ node: SequenceExprSyntax) -> Bool {
            guard let first = node.firstToken(viewMode: .sourceAccurate),
                  let last = node.lastToken(viewMode: .sourceAccurate) else { return true }
            return node.tokens(viewMode: .sourceAccurate).contains { token in
                (token.id != first.id && containsIntentionalComment(token.leadingTrivia)) ||
                    (token.id != last.id && containsIntentionalComment(token.trailingTrivia))
            }
        }

        private func containsIntentionalComment(_ trivia: Trivia) -> Bool {
            trivia.contains { piece in
                if case let .lineComment(comment) = piece,
                   let start = comment.range(of: "swiftlint:")?.lowerBound {
                    let command = Command(commandString: String(comment[start...]), line: 1, range: 0..<0)
                    return command.action == .invalid || command.modifier == .invalid || command.ruleIdentifiers.isEmpty
                }
                switch piece {
                case .lineComment, .blockComment, .docLineComment, .docBlockComment: return true
                default: return false
                }
            }
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(SequenceExprSyntax.self) || current.is(TupleExprSyntax.self) ||
                    current.is(IfConfigDeclSyntax.self) || current.is(MacroExpansionExprSyntax.self) ||
                    current.is(MacroExpansionDeclSyntax.self) || current.is(AttributeSyntax.self) ||
                    current.is(StringLiteralExprSyntax.self) || current.is(RegexLiteralExprSyntax.self) {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
