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
            This optional advisory reports an unpatterned `catch` whose only statement is an unlabeled
            `continue`, when its `do` statement is directly in a `for`, `while`, or `repeat` body. It does not
            infer the error-handling strategy. Skipping a failed element can be intentional, for example during
            best-effort processing; counters, collected errors, or other policies may be appropriate.

            Only a `do` with one catch is checked. Patterns, `where` clauses, labeled continues, typed `do`
            throws clauses, comments attached to the `do` item, attributed contexts, macros, conditional
            compilation, and malformed `do` or catch statements are skipped. This conservative comment
            exclusion can miss other cases and cannot prove whether a reason exists elsewhere. This hint does not
            move or remove code and provides no automatic correction. `outer_loop_continue` checks a labeled-loop
            concern, while `untyped_error_in_catch` checks catch bindings.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "for item in items { do { try work(item) } catch { log(error); continue } }",
            "for item in items { do { try work(item) } catch SomeError.expected { continue } }",
            "for item in items { do { try work(item) } catch { /* expected */ continue } }",
            "outer: for item in items { do { try work(item) } catch { continue outer } }",
            "for item in items { if ready { do { try work(item) } catch { continue } } }",
            "func f() { do { try work() } catch { return } }",
        ]),
        triggeringExamples: #examples([
            "for item in items { do { try work(item) } ↓catch { continue } }",
            "while ready { do { try work() } ↓catch { continue } }",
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
                  doStatement.catchClauses.count == 1, !containsComment(doItem),
                  !containsExcludedSyntax(Syntax(doStatement)),
                  isDirectlyInLoop(doStatement), !hasExcludedAncestor(doStatement) else { return }
            violations.append(node.catchKeyword.positionAfterSkippingLeadingTrivia)
        }

        private func isDirectlyInLoop(_ node: DoStmtSyntax) -> Bool {
            guard let item = node.parent?.as(CodeBlockItemSyntax.self),
                  let list = item.parent?.as(CodeBlockItemListSyntax.self),
                  let body = list.parent?.as(CodeBlockSyntax.self), let owner = body.parent else { return false }
            if let loop = owner.as(ForStmtSyntax.self) {
                return loop.body.id == body.id
            }
            if let loop = owner.as(WhileStmtSyntax.self) {
                return loop.body.id == body.id
            }
            if let loop = owner.as(RepeatStmtSyntax.self) {
                return loop.body.id == body.id
            }
            return false
        }

        private func containsComment(_ node: some SyntaxProtocol) -> Bool {
            node.tokens(viewMode: .sourceAccurate).contains { token in
                (token.leadingTrivia + token.trailingTrivia).contains { piece in
                    switch piece {
                    case .lineComment, .blockComment, .docLineComment, .docBlockComment:
                        true
                    default:
                        false
                    }
                }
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
