import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct SingleBareCatchRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "single_bare_catch",
        name: "Single Bare Catch",
        description: "Review a single unpatterned catch with a nonempty body",
        rationale: """
            This optional project advisory reports an unpatterned `catch` with a nonempty body when it is the only
            catch clause of a `do` statement directly represented as a code-block item. A labeled `do` wrapped by
            a labeled statement is outside this check. It does not infer a function's error contract or claim that a
            handler is incorrect. Catching any error can be intentional at an API boundary, for logging, or when
            translating errors into another result; projects can use exclusions for such cases.

            Empty catch bodies, patterned or multiple catches, typed `do` throws clauses, malformed do/catch syntax,
            and comments attached to the do item are skipped. A `throw` or `continue` anywhere in the catch body,
            even in a nested scope, also causes a skip; this is a syntactic exclusion, not proof of propagation or
            of an error being handled. Macro syntax, conditional compilation, source-location directives and
            attributes in the do item or enclosing context are excluded. These conservative exclusions can skip
            otherwise valid code. `untyped_error_in_catch` addresses explicit untyped bindings; its correction can
            produce a bare catch that this advisory reports. `no_empty_block` addresses empty blocks. This rule does
            not change code, add catch patterns, or provide a correction.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "do { try work() } catch {}",
            "do { try work() } catch { /* intentional */ }",
            "do { try work() } catch SomeError.expected { log(error) }",
            "do { try work() } catch SomeError.expected { log(error) } catch { recover(error) }",
            "func f() throws { do { try work() } catch { throw error } }",
            "for item in items { do { try work(item) } catch { continue } }",
            "do { try work() } catch { /* expected */ log(error) }",
            "@MainActor func f() { do { try work() } catch { log(error) } }",
        ]),
        triggeringExamples: #examples([
            "func f() { do { try work() } ↓catch { log(error) } }",
            "func f() { do { try work() } ↓catch { report(error); recover() } }",
        ])
    )
}

private extension SingleBareCatchRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: CatchClauseSyntax) {
            guard !node.hasError, node.catchKeyword.presence == .present, node.catchItems.isEmpty,
                  !node.body.statements.isEmpty,
                  let clauses = node.parent?.as(CatchClauseListSyntax.self),
                  let doStatement = clauses.parent?.as(DoStmtSyntax.self),
                  let doItem = doStatement.parent?.as(CodeBlockItemSyntax.self),
                  !doStatement.hasError, doStatement.throwsClause == nil, doStatement.catchClauses.count == 1,
                  !containsComment(doItem), !containsExcludedSyntax(Syntax(doItem)),
                  !containsThrowOrContinue(Syntax(node.body)), !hasExcludedAncestor(doStatement) else { return }
            violations.append(node.catchKeyword.positionAfterSkippingLeadingTrivia)
        }

        private func containsComment(_ node: some SyntaxProtocol) -> Bool {
            node.tokens(viewMode: .sourceAccurate).contains { token in
                token.leadingTrivia.containsComments || token.trailingTrivia.containsComments
            }
        }

        private func containsExcludedSyntax(_ node: Syntax) -> Bool {
            if node.is(IfConfigDeclSyntax.self) || node.is(PoundSourceLocationSyntax.self) ||
                node.is(MacroExpansionExprSyntax.self) || node.is(MacroExpansionDeclSyntax.self) ||
                node.is(AttributeSyntax.self) {
                return true
            }
            return node.children(viewMode: .sourceAccurate).contains { containsExcludedSyntax($0) }
        }

        private func containsThrowOrContinue(_ node: Syntax) -> Bool {
            if node.is(ThrowStmtSyntax.self) || node.is(ContinueStmtSyntax.self) {
                return true
            }
            return node.children(viewMode: .sourceAccurate).contains { containsThrowOrContinue($0) }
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
