import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct EmptyCatchHandlerRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "empty_catch_handler",
        name: "Empty Catch Handler",
        description: "Review uncommented catch handlers that leave errors unhandled",
        rationale: """
            This optional advisory reports a catch body with no statements and no comments attached to its
            catch clause. A finding asks for manual review; it does not determine whether ignoring an error is
            appropriate or require logging. Intentional cancellation handling and API boundaries may warrant an
            exception. Ordinary comments attached to the catch clause are conservatively treated as an exception.
            Recognized SwiftLint line-comment commands are handled by the normal disable-command machinery instead;
            block and documentation comments are not interpreted as commands. Use SwiftLint exclusions or disable
            commands for other intentional cases.

            Both unpatterned and patterned catches are checked, including catches in typed `do` statements and
            multiple-catch chains. Conditional-compilation branches are inspected as written; a catch body
            containing conditional-compilation syntax is not considered empty. Macro and attribute arguments are
            not inspected or expanded. Malformed catch clauses are skipped. The opt-in `no_empty_block` rule may
            report the same empty block if enabled and configured to check it; choose the desired rules together.
            An unconditional catch that only discards its implicit or explicitly bound error has the same
            effect as an empty handler. A comment can document an intentional discard. A selective pattern,
            a typed `do`, another statement or an expression that inspects the error keeps its own meaning.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "do { try work() } catch { /* intentionally ignored */ }",
            "do { try work() } catch { recover(error) }",
            "do { try work() } catch { throw error }",
            "do { try work() } catch { _ = record(error) }",
            "#example({ do { try work() } catch {} })",
        ]),
        triggeringExamples: #examples([
            "do { try work() } ↓catch {}",
            "do { try work() } ↓catch { _ = error }",
            "do { try work() } ↓catch let failure { _ = failure }",
            "do { try work() } ↓catch SomeError.expected {}",
            "do { try work() } catch SomeError.expected { recover() } ↓catch {}",
        ])
    )
}

private extension EmptyCatchHandlerRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: CatchClauseSyntax) {
            guard !node.hasError, node.catchKeyword.presence == .present,
                  node.body.leftBrace.presence == .present, node.body.rightBrace.presence == .present,
                  node.body.statements.isEmpty || node.onlyDiscardsCaughtError,
                  !containsComment(node), !isInsideExcludedSyntax(node) else { return }
            violations.append(node.catchKeyword.positionAfterSkippingLeadingTrivia)
        }

        private func containsComment(_ node: some SyntaxProtocol) -> Bool {
            node.tokens(viewMode: .sourceAccurate).contains { token in
                containsIntentionalComment(token.leadingTrivia) || containsIntentionalComment(token.trailingTrivia)
            }
        }

        private func containsIntentionalComment(_ trivia: Trivia) -> Bool {
            trivia.contains { piece in
                if case let .lineComment(comment) = piece,
                   let start = comment.range(of: "swiftlint:")?.lowerBound {
                    let command = Command(commandString: String(comment[start...]), line: 1, range: 0..<0)
                    return command.action == .invalid || command.modifier == .invalid || command.ruleIdentifiers.isEmpty
                }
                return !piece.isWhitespace && !piece.isNewline
            }
        }

        private func isInsideExcludedSyntax(_ node: some SyntaxProtocol) -> Bool {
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

private extension CatchClauseSyntax {
    var onlyDiscardsCaughtError: Bool {
        guard parent?.parent?.as(DoStmtSyntax.self)?.throwsClause == nil else { return false }
        let binding: String
        if catchItems.isEmpty {
            binding = "error"
        } else {
            guard let item = catchItems.onlyElement, item.whereClause == nil,
                  let pattern = item.pattern?.as(ValueBindingPatternSyntax.self),
                  let name = pattern.pattern.as(IdentifierPatternSyntax.self)?.identifier.identifier
            else { return false }
            binding = name.name
        }
        return body.statements.allSatisfy { statement in
            guard let sequence = statement.item.as(SequenceExprSyntax.self) else { return false }
            let operands = Array(sequence.elements)
            return operands.count == 3 && operands[0].is(DiscardAssignmentExprSyntax.self) &&
                operands[1].is(AssignmentExprSyntax.self) &&
                operands[2].as(DeclReferenceExprSyntax.self)?.baseName.identifier?.name == binding
        }
    }
}
