import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct FinalBareReturnRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "final_bare_return",
        name: "Final Bare Return",
        description: "Review a final bare return in a function without an explicit return clause",
        rationale: """
            This optional advisory reports a value-less `return` when it is the last direct body item of a function
            without an explicit return clause and at least one other body item precedes it. A sole `return`, early
            exits, returns in nested branches, returns with values, and functions with explicit return clauses are
            outside this check. Initializers, accessors and closures are not checked as independent targets.

            Functions with syntax errors, attributes, conditional compilation, source-location directives, or macro
            syntax in their declaration are skipped, as are functions in attributed, macro, or conditional-compilation
            contexts. These conservative exclusions include such syntax in nested scopes. Result-builder and other
            contextual behavior cannot always be inferred; use project exclusions where appropriate. This rule does
            not prove that removing a return is safe, and does not change code or comments.

            `implicit_return` checks configurable single-return bodies, while `redundant_void_return` addresses the
            return type annotation. Those rules do not cover this narrower multi-item advisory.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func f() { return }",
            "func f() { if ready { return }; work() }",
            "func f() { if ready { return } }",
            "func f() -> Void { work(); return }",
            "func f() -> Int? { return nil }",
            "func f() { let body = { work(); return }; body() }",
            "@MainActor func f() { work(); return }",
            "func f() {\n#if DEBUG\nwork()\n#endif\nreturn\n}",
        ]),
        triggeringExamples: #examples([
            "func f() { work(); ↓return }",
            "func f() async throws { try await work(); ↓return }",
            "func f() { if ready { work() }; ↓return }",
            "func f() { work(); ↓return // explanation\n}",
        ])
    )
}

private extension FinalBareReturnRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) {
            guard !node.hasError, node.attributes.isEmpty, node.signature.returnClause == nil,
                  let body = node.body, body.statements.count > 1, let last = body.statements.last,
                  let statement = last.item.as(ReturnStmtSyntax.self), statement.expression == nil,
                  statement.returnKeyword.presence == .present,
                  !hasExcludedAncestor(node), !containsExcludedSyntax(Syntax(node)) else { return }
            violations.append(statement.returnKeyword.positionAfterSkippingLeadingTrivia)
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
