import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct SilentCatchContinueRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "silent_catch_continue",
        name: "Silent Catch Continue",
        description: "Review a catch that only continues the surrounding loop",
        rationale: """
            This optional advisory reports each unpatterned `catch` whose only statement is an unlabeled
            `continue`, when the catch is inside a `for`, `while`, or `repeat` body. The search crosses nested
            control flow but stops at a function, closure, accessor, or type boundary. Multiple catch clauses are
            checked independently. The rule does not infer the error-handling strategy. Skipping a failed element
            can be intentional, for example during best-effort processing; counters, collected errors, or other
            policies may be appropriate.

            Patterns, `where` clauses, labeled continues, typed `do` throws clauses, comments attached to the
            entire `do` item, macros, conditional compilation, and malformed `do` or catch statements are skipped.
            Recognized SwiftLint line-comment commands are handled by the normal disable-command machinery instead;
            block and documentation comments are not interpreted as commands. This conservative comment exclusion
            can miss other cases and cannot prove whether a reason exists elsewhere. Annotated contexts are allowed,
            but macro expansions and attribute arguments are excluded. This hint does not move or remove code and
            provides no automatic correction. `outer_loop_continue` checks a labeled-loop concern, while
            `untyped_error_in_catch` checks catch bindings.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "for item in items { do { try work(item) } catch { log(error); continue } }",
            "for item in items { do { try work(item) } catch SomeError.expected { continue } }",
            "for item in items { do { try work(item) } catch { /* expected */ continue } }",
            "outer: for item in items { do { try work(item) } catch { continue outer } }",
            "func f() { do { try work() } catch { return } }",
        ]),
        triggeringExamples: #examples([
            "for item in items { do { try work(item) } ↓catch { continue } }",
            "while ready { do { try work() } ↓catch { continue } }",
            "for x in xs { if ready { do { try work(x) } ↓catch { continue } } }",
            "for x in xs { do { try work(x) } catch Failure.expected {} ↓catch { continue } }",
            "repeat { do { try work() } ↓catch { continue } } while ready",
        ])
    )
}

private extension SilentCatchContinueRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: CatchClauseSyntax) {
            guard !node.hasError, node.catchKeyword.presence == .present, node.catchItems.isEmpty,
                  node.body.statements.count == 1, let item = node.body.statements.first,
                  let statement = item.item.as(ContinueStmtSyntax.self), statement.label == nil,
                  statement.continueKeyword.presence == .present,
                  let clauses = node.parent?.as(CatchClauseListSyntax.self),
                  let doStatement = clauses.parent?.as(DoStmtSyntax.self),
                  let doItem = doStatement.parent?.as(CodeBlockItemSyntax.self),
                  !doStatement.hasError, doStatement.throwsClause == nil,
                  !containsComment(doItem),
                  !containsExcludedSyntax(Syntax(doStatement)),
                  isInsideLoopBody(doStatement), !hasExcludedAncestor(doStatement) else { return }
            violations.append(node.catchKeyword.positionAfterSkippingLeadingTrivia)
        }

        private func isInsideLoopBody(_ node: DoStmtSyntax) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(FunctionDeclSyntax.self) || current.is(InitializerDeclSyntax.self) ||
                    current.is(DeinitializerDeclSyntax.self) || current.is(AccessorDeclSyntax.self) ||
                    current.is(SubscriptDeclSyntax.self) || current.is(ClosureExprSyntax.self) ||
                    current.asProtocol((any DeclGroupSyntax).self) != nil {
                    return false
                }
                if let body = current.as(CodeBlockSyntax.self), let owner = body.parent {
                    if let loop = owner.as(ForStmtSyntax.self), loop.body.id == body.id {
                        return true
                    }
                    if let loop = owner.as(WhileStmtSyntax.self), loop.body.id == body.id {
                        return true
                    }
                    if let loop = owner.as(RepeatStmtSyntax.self), loop.body.id == body.id {
                        return true
                    }
                }
                ancestor = current.parent
            }
            return false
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

        private func containsExcludedSyntax(_ node: Syntax) -> Bool {
            if node.is(IfConfigDeclSyntax.self) || node.is(MacroExpansionExprSyntax.self) ||
                node.is(MacroExpansionDeclSyntax.self) {
                return true
            }
            return node.children(viewMode: .sourceAccurate).contains { containsExcludedSyntax($0) }
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(IfConfigDeclSyntax.self) || current.is(MacroExpansionExprSyntax.self) ||
                    current.is(MacroExpansionDeclSyntax.self) || current.is(AttributeSyntax.self) {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
