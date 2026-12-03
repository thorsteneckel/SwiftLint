import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct SimpleBinaryContinuationIndentationRule: Rule {
    var configuration = SimpleBinaryContinuationIndentationConfiguration()

    static let description = RuleDescription(
        identifier: "simple_binary_continuation_indentation",
        name: "Simple Binary Continuation Indentation",
        description: "Review indentation of a simple wrapped binary expression",
        rationale: """
            This optional, uncalibrated style checks an unfolded three-element binary expression with two simple
            written names or numeric literals and a `+`, `-`, `*`, or `/` token. It checks only the form where the
            operator is on the left operand's physical line and the right operand begins on a later line. The expected
            indentation is the leading spaces of the left operand's line plus `indentation_width` spaces. Four spaces
            is a proposed default, not evidence of an adopted formatter profile.

            This syntax-only advisory does not resolve operator overloads or precedence and makes no claim about
            value or behavior. Multiple operators in one sequence, nested binary sequences, parenthesized expressions,
            prefix operators, macro or attribute arguments, conditional-compilation branches and malformed syntax are
            excluded. A simple sequence may also appear inside a call, array or subscript. Strings and regex contexts
            are skipped. Tabs in measured indentation or token gaps, comments in checked gaps and raw comment or `#`
            markers before the left operand on its line cause conservative skips; tabs elsewhere do not. Valid SwiftLint
            line commands in the operator-to-operand gap use normal directive handling. The rule does not check
            leading-operator layouts or complex chains.

            General `indentation_width` checks may overlap, and a wrapped initializer or argument rule may check a
            different boundary of the same expression. Coordinate the choice with the actual formatter before
            enabling this rule. It provides no automatic correction or complete coverage of another linter's policy.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let x = a + b",
            "let x = a +\n    b",
            "let x = a +\n  // explanation\n  b",
            "let x = a +\n  b + c",
            "let x = (a +\n  b)",
        ]),
        triggeringExamples: #examples([
            "let x = a +\n  ↓b",
            "let x = 1 *\n  ↓2",
        ])
    )
}

private extension SimpleBinaryContinuationIndentationRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var sourceBytes = Array(file.contents.utf8)

        override func visitPost(_ node: SequenceExprSyntax) {
            let elements = Array(node.elements)
            guard !node.hasError, elements.count == 3, !hasExcludedAncestor(node),
                  isSimpleOperand(elements[0]), isSimpleOperand(elements[2]),
                  let binary = elements[1].as(BinaryOperatorExprSyntax.self),
                  ["+", "-", "*", "/"].contains(binary.operator.text),
                  let left = elements[0].firstToken(viewMode: .sourceAccurate),
                  let leftLast = elements[0].lastToken(viewMode: .sourceAccurate),
                  let right = elements[2].firstToken(viewMode: .sourceAccurate) else { return }
            check(left: left, leftLast: leftLast, operator: binary.operator, right: right)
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

        private func check(
            left: TokenSyntax,
            leftLast: TokenSyntax,
            operator operation: TokenSyntax,
            right: TokenSyntax
        ) {
            guard left.presence == .present, leftLast.presence == .present, operation.presence == .present,
                  right.presence == .present,
                  leftLast.nextToken(viewMode: .sourceAccurate)?.id == operation.id,
                  operation.nextToken(viewMode: .sourceAccurate)?.id == right.id else { return }
            let leftStart = left.positionAfterSkippingLeadingTrivia.utf8Offset
            let leftEnd = leftLast.endPositionBeforeTrailingTrivia.utf8Offset
            let opStart = operation.positionAfterSkippingLeadingTrivia.utf8Offset
            let opEnd = operation.endPositionBeforeTrailingTrivia.utf8Offset
            let rightStart = right.positionAfterSkippingLeadingTrivia.utf8Offset
            guard leftStart >= 0, leftStart <= leftEnd, leftEnd <= opStart, opStart <= opEnd,
                  opEnd <= rightStart, rightStart <= sourceBytes.count else { return }
            let beforeOp = leftLast.trailingTrivia + operation.leadingTrivia
            guard beforeOp.sourceLength.utf8Length == opStart - leftEnd,
                  beforeOp.allSatisfy({
                      if case .spaces = $0 {
                          true
                      } else {
                          false
                      }
                  }) else { return }
            let afterOp = operation.trailingTrivia + right.leadingTrivia
            guard afterOp.sourceLength.utf8Length == rightStart - opEnd,
                  afterOp.contains(where: \.isNewline), afterOp.allSatisfy(isAllowedGapPiece) else { return }
            let newline: (UInt8) -> Bool = { $0 == 10 || $0 == 13 }
            guard !sourceBytes[leftStart..<opStart].contains(where: newline) else { return }
            let leftLine = sourceBytes[..<leftStart].lastIndex(where: newline).map { $0 + 1 } ?? 0
            let rightLine = sourceBytes[..<rightStart].lastIndex(where: newline).map { $0 + 1 } ?? 0
            let prefixBytes = sourceBytes[leftLine..<leftStart]
            let prefix = prefixBytes.prefix { $0 == 32 || $0 == 9 }
            let indent = sourceBytes[rightLine..<rightStart]
            guard !prefix.contains(9), indent.allSatisfy({ $0 == 32 }),
                  let rawPrefix = String(bytes: prefixBytes, encoding: .utf8),
                  !rawPrefix.contains("//"), !rawPrefix.contains("/*"), !rawPrefix.contains("#") else { return }
            if indent.count < prefix.count || indent.count - prefix.count != configuration.indentationWidth {
                violations.append(right.positionAfterSkippingLeadingTrivia)
            }
        }

        private func isAllowedGapPiece(_ piece: TriviaPiece) -> Bool {
            switch piece {
            case .spaces, .newlines, .carriageReturns, .carriageReturnLineFeeds:
                return true
            case let .lineComment(comment):
                guard let start = comment.range(of: "swiftlint:")?.lowerBound else { return false }
                let command = Command(commandString: String(comment[start...]), line: 1, range: 0..<0)
                return command.action != .invalid && command.modifier != .invalid && !command.ruleIdentifiers.isEmpty
            default:
                return false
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
