import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct CompactEmptyTypeBodyRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "compact_empty_type_body",
        name: "Compact Empty Type Body",
        description: "Review multiline empty type and extension bodies",
        rationale: """
            A project may prefer a compact body for a type or extension with no written members. This optional
            advisory reports a multiline member block only when its braces contain whitespace and no members.
            It covers classes, structures, enumerations, actors, protocols, and extensions. Comments and
            conditional-compilation members are preserved; attributed declarations and macro contexts are skipped.

            An empty declaration can be intentional, for example as a marker, conformance, or extension point.
            The rule does not suggest deleting it or prove that changing its source layout is harmless. It offers
            no automatic correction; coordinate this policy with the project's formatter.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "class A {}",
            "struct S { }",
            "enum E { case value }",
            "protocol P { func work() }",
            "class A {\n    // Intentional marker\n}",
            "class A {\n    /* Intentional marker */\n}",
            "class A {\n#if DEBUG\n    func work() {}\n#endif\n}",
            "@Example class A {\n}",
            "#example { class A {\n} }",
            "func work() {\n}",
            "class A {\n".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "class A ↓{\n}",
            "struct S ↓{\n}",
            "enum E ↓{\n}",
            "actor Worker ↓{\n}",
            "protocol P ↓{\n}",
            "extension S ↓{\n}",
            "class A ↓{\r\n}",
            "class A ↓{\r}",
            "class Outer { class Inner ↓{\n} }",
            "let emoji = \"😀\"; class A ↓{\n}".asExample(testWrappingInString: false),
        ])
    )
}

private extension CompactEmptyTypeBodyRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)

        override func visitPost(_ node: MemberBlockSyntax) {
            switch node.parent?.kind {
            case .actorDecl, .classDecl, .enumDecl, .extensionDecl, .protocolDecl, .structDecl:
                break
            default:
                return
            }
            guard !node.hasError, node.members.isEmpty, node.leftBrace.presence == .present,
                  node.rightBrace.presence == .present, !hasExcludedAncestor(node) else { return }
            let start = node.leftBrace.endPositionBeforeTrailingTrivia.utf8Offset
            let end = node.rightBrace.positionAfterSkippingLeadingTrivia.utf8Offset
            guard start >= 0, start < end, end <= bytes.count else { return }
            let interior = bytes[start..<end]
            guard interior.contains(where: { $0 == 10 || $0 == 13 }),
                  let text = String(bytes: interior, encoding: .utf8), text.allSatisfy(\.isWhitespace) else { return }
            violations.append(node.leftBrace.positionAfterSkippingLeadingTrivia)
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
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
