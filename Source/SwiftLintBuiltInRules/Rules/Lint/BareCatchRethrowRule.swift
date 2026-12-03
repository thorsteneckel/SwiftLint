import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct BareCatchRethrowRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "bare_catch_rethrow",
        name: "Bare Catch Rethrow",
        description: "Review a single unpatterned catch that only throws error",
        rationale: """
            This optional advisory reports a `do` statement with exactly one unpatterned `catch` whose sole direct
            body item is the written statement `throw error`. The `do` must be a direct code-block item and must
            not have a typed throws clause. Other catch patterns, multiple handlers, parenthesized or qualified
            expressions, additional statements, and labeled `do` statements are outside this narrow check.

            Comments attached to the `do` item, syntax errors, macros, attributes, conditional compilation, and
            source-location directives in the item or its enclosing context are conservatively skipped. A separate
            source-location directive in a sibling item is not inspected. This is a syntax-only advisory, not a
            proof of symbol resolution, control flow, or equivalent error propagation.
            The surrounding scope, typed throws, `defer`, and intended debugging or API behavior may matter.
            No handler or enclosing scope is removed and no automatic correction is provided. `single_bare_catch`
            excludes catches containing a throw, while `untyped_error_in_catch` addresses explicit bindings.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f() throws { do { try work() } catch let failure { throw failure } }",
            "func f() throws { do { try work() } catch { log(error); throw error } }",
            "func f() throws { do { try work() } catch { throw other } }",
            "func f() throws { do { try work() } catch { throw (error) } }",
            "func f() throws { do { try work() } catch { /* intentional */ throw error } }",
            "func f() throws { do { try work() } catch Specific.failed { throw error } catch { throw error } }",
            "@MainActor func f() throws { do { try work() } catch { throw error } }",
            "#if DEBUG\nfunc f() throws { do { try work() } catch { throw error } }\n#endif",
        ]),
        triggeringExamples: #examples([
            "func f() throws { do { try work() } ↓catch { throw error } }",
            "func f() async throws { do { try await work() } ↓catch { throw error } }",
        ])
    )
}

private extension BareCatchRethrowRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: DoStmtSyntax) {
            guard !node.hasError, node.throwsClause == nil,
                  let item = node.parent?.as(CodeBlockItemSyntax.self),
                  let handler = node.catchClauses.onlyElement, handler.catchItems.isEmpty,
                  handler.catchKeyword.presence == .present,
                  let statement = handler.body.statements.onlyElement?.item.as(ThrowStmtSyntax.self),
                  let reference = statement.expression.as(DeclReferenceExprSyntax.self),
                  reference.baseName.presence == .present, reference.baseName.text == "error",
                  reference.argumentNames == nil,
                  !containsComment(item), !containsExcludedSyntax(Syntax(item)),
                  !hasExcludedAncestor(node) else { return }
            violations.append(handler.catchKeyword.positionAfterSkippingLeadingTrivia)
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

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(IfConfigDeclSyntax.self) || current.is(PoundSourceLocationSyntax.self) ||
                    current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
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
