import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct FinalBareReturnRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "final_bare_return",
        name: "Final Bare Return",
        description: "Review a final bare return in a function with a syntactically void return type",
        rationale: """
            This optional advisory reports a value-less `return` when it is the last direct body item of a function
            with no return clause or with a return type written as `Void` or `()`. A sole direct `return` is included.
            Early exits, returns in nested branches, returns with values, and other written return types are outside
            this check. Initializers, accessors and closures are not checked as independent targets. The spelling
            `Void` can refer to a shadowing declaration; this syntax-only rule cannot resolve the actual type.

            Functions with syntax errors, conditional compilation, source-location directives, or macro syntax in
            their declaration are skipped, as are functions in macro or conditional-compilation contexts. These
            conservative exclusions include such syntax in nested scopes, except inside attributes, which are not
            inspected. Attributes on functions or their enclosing contexts are allowed, but functions written inside
            attribute arguments are excluded. Result-builder and
            other contextual behavior cannot always be inferred; use project exclusions where appropriate. This rule
            does not prove that removing a return is safe, and does not change code or comments.

            `implicit_return` checks configurable single-return bodies, while `redundant_void_return` addresses the
            return type annotation; their scopes can overlap this advisory.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func f() { if ready { return }; work() }",
            "func f() { if ready { return } }",
            "func f() -> Int? { return nil }",
            "func f() { let body = { work(); return }; body() }",
            "func f() {\n#if DEBUG\nwork()\n#endif\nreturn\n}",
        ]),
        triggeringExamples: #examples([
            "func f() { ↓return }",
            "func f() -> Void { work(); ↓return }",
            "func f() -> () { ↓return }",
            "@MainActor func f() { work(); ↓return }",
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
            guard !node.hasError, hasSupportedReturnType(node),
                  let body = node.body, let last = body.statements.last,
                  let statement = last.item.as(ReturnStmtSyntax.self), statement.expression == nil,
                  statement.returnKeyword.presence == .present,
                  !hasExcludedAncestor(node), !containsExcludedSyntax(Syntax(node)) else { return }
            violations.append(statement.returnKeyword.positionAfterSkippingLeadingTrivia)
        }

        private func hasSupportedReturnType(_ node: FunctionDeclSyntax) -> Bool {
            guard let type = node.signature.returnClause?.type else { return true }
            if let identifier = type.as(IdentifierTypeSyntax.self) {
                return identifier.name.text == "Void" && identifier.genericArgumentClause == nil
            }
            return type.as(TupleTypeSyntax.self)?.elements.isEmpty == true
        }

        private func containsExcludedSyntax(_ node: Syntax) -> Bool {
            // Attribute arguments are not part of the function body; their own functions are excluded by ancestry.
            if node.is(AttributeSyntax.self) {
                return false
            }
            if node.is(IfConfigDeclSyntax.self) || node.is(PoundSourceLocationSyntax.self) ||
                node.is(MacroExpansionExprSyntax.self) || node.is(MacroExpansionDeclSyntax.self) {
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
