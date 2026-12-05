import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct UnusedVoidExpressionRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "unused_void_expression",
        name: "Unused Void Expression",
        description: "Review standalone Void literals before another statement",
        rationale: """
            A standalone `()` before another statement can be accidental or an intentional no-op. This optional
            advisory reviews direct Void literals that are not the last item in a statement list. Literals with
            comments inside the parentheses or adjacent on the same line are skipped.
            It skips closures, attributed declarations, macro and conditional-compilation contexts, and lists
            containing conditional-compilation directives. It does not report return values, arguments, bindings,
            or calls. The rule does not resolve result builders or prove that removing an expression is safe,
            and offers no automatic correction.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f() { () }",
            "func f() -> Void { return () }",
            "func f() { let value = (); consume(value) }",
            "func f() { consume(()); work() }",
            "func f() { /* intentional */ (); work() }",
            "func f() { () /* intentional */; work() }",
            "let closure = { () in (); work() }",
            "@Example func f() { (); work() }",
            "func f() {\n#if DEBUG\n()\nwork()\n#endif\n}",
            "func f() {\n()\n#if DEBUG\nwork()\n#endif\n}",
        ]),
        triggeringExamples: #examples([
            "func f() { ↓(); work() }",
            "func f() { ↓(); ↓(); work() }",
            "func f() { if ready { ↓(); work() } }",
            "func f() { ↓( ); work() }",
        ])
    )
}

private extension UnusedVoidExpressionRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ items: CodeBlockItemListSyntax) {
            guard !items.hasError, !hasExcludedContext(items),
                  !items.contains(where: { $0.item.is(IfConfigDeclSyntax.self) }) else { return }
            for item in items.dropLast() {
                guard !item.hasError, let tuple = item.item.as(TupleExprSyntax.self),
                      tuple.elements.isEmpty, tuple.leftParen.presence == .present,
                      tuple.rightParen.presence == .present, !hasAdjacentComments(tuple, in: item) else { continue }
                violations.append(tuple.leftParen.positionAfterSkippingLeadingTrivia)
            }
        }

        private func hasAdjacentComments(_ tuple: TupleExprSyntax, in item: CodeBlockItemSyntax) -> Bool {
            let before = (tuple.leftParen.previousToken(viewMode: .sourceAccurate)?.trailingTrivia ?? []) +
                tuple.leftParen.leadingTrivia
            let sameLineBefore = Trivia(pieces: before.reversed().prefix { !$0.isNewline }.reversed())
            let afterRightParen = Trivia(pieces: tuple.rightParen.trailingTrivia.prefix { !$0.isNewline })
            let after = item.lastToken(viewMode: .sourceAccurate)?.trailingTrivia ?? []
            let sameLineAfter = Trivia(pieces: after.prefix { !$0.isNewline })
            return sameLineBefore.containsComments || tuple.leftParen.trailingTrivia.containsComments ||
                tuple.rightParen.leadingTrivia.containsComments || afterRightParen.containsComments ||
                sameLineAfter.containsComments
        }

        private func hasExcludedContext(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(ClosureExprSyntax.self) || current.is(IfConfigDeclSyntax.self) ||
                    current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) {
                    return true
                }
                if let declaration = current.asProtocol((any WithAttributesSyntax).self),
                   !declaration.attributes.isEmpty {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
