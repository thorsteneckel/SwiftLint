import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct BlankLineAtTypeBoundaryRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "blank_line_at_type_boundary",
        name: "Blank Line at Type Boundary",
        description: "Separate adjacent type declarations and neighboring functions with a blank line",
        rationale: """
            Treat nominal types, extensions and type aliases as separate declarations at file or member scope.
            A neighboring function or another type starts a new group. Put the blank line before the next
            declaration's documentation and attributes. An empty line inside a comment is part of the comment.
            Each conditional-compilation branch is measured independently.

            Configure `blank_line_between_global_functions` and `blank_line_between_methods` for function-only
            pairs. Local declarations inside executable code and generated-file exclusions follow their own policy.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "struct First {}\n\nstruct Second {}",
            "struct First {}\n\n/// Count.\n@MainActor\nfunc count() {}",
            "func outer() { struct Inner {}; func helper() {} }",
            "struct First {}\nlet value = 0\nstruct Second {}",
            "func first() {}\nfunc second() {}",
        ]),
        triggeringExamples: #examples([
            "struct First {}\n↓enum Second {}",
            "actor First {}\n/// Count.\n@MainActor\n↓func count() {}",
            "func run() {}\n↓struct Options {}",
            "struct Outer {\n    enum Inner {}\n    ↓func act() {}\n}",
            "#if DEBUG\nstruct First {}\n↓protocol Second {}\n#endif",
        ])
    )
}

private extension BlankLineAtTypeBoundaryRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visit(_: CodeBlockSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

        override func visit(_: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

        override func visitPost(_ node: CodeBlockItemListSyntax) {
            check(node, declaration: { $0.item.as(DeclSyntax.self) })
        }

        override func visitPost(_ node: MemberBlockItemListSyntax) {
            check(node, declaration: { $0.decl })
        }

        private func check<Items: SyntaxCollection>(_ items: Items, declaration: (Items.Element) -> DeclSyntax?) {
            for (previous, next) in zip(items, items.dropFirst()) {
                guard !previous.hasError, !next.hasError,
                      let left = declaration(previous), let right = declaration(next),
                      let first = introducer(of: left), let second = introducer(of: right),
                      first.tokenKind != .keyword(.func) || second.tokenKind != .keyword(.func),
                      !(previous.trailingTrivia + next.leadingTrivia).hasBlankLineBeforeDocumentation
                else { continue }
                violations.append(second.positionAfterSkippingLeadingTrivia)
            }
        }

        private func introducer(of declaration: DeclSyntax) -> TokenSyntax? {
            declaration.asProtocol((any DeclGroupSyntax).self)?.introducer ??
                declaration.as(TypeAliasDeclSyntax.self)?.typealiasKeyword ??
                declaration.as(FunctionDeclSyntax.self)?.funcKeyword
        }
    }
}
