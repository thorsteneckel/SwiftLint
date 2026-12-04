import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct EmptyPrivateFinalClassRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "empty_private_final_class",
        name: "Empty Private Final Class",
        description: "Review a compact private final class without written members",
        rationale: """
            This optional advisory reports a file-level class with exactly the `private` and `final` modifiers,
            no attributes, generic parameters, inheritance or conformances, and no written members. Its braces
            must be on one line with only ASCII spaces or tabs between them. Nested or local classes, conditional
            compilation, malformed declarations, and comments inside the declaration are outside this check.
            Comments immediately before or after a declaration do not suppress it.

            This is a review hint, not proof that the class is unused or semantically empty. A private final class
            can carry identity or serve as a marker, and an extension in the same file may supply members. The
            rule does not resolve references, extensions, runtime behavior, or intent, and it offers no automatic
            correction or deletion. `no_empty_block` covers other block kinds; `compact_empty_type_body` concerns
            the layout of multiline empty type bodies.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "private final class Marker {\n}",
            "private class Marker {}",
            "final class Marker {}",
            "fileprivate final class Marker {}",
            "private final class Marker: Base {}",
            "private final class Marker<T> {}",
            "@Example private final class Marker {}",
            "private final class Marker { /* intentional */ }",
            "private /* intentional */ final class Marker {}",
            "private final class Marker { func work() {} }",
            "struct Outer { private final class Marker {} }",
            "#if DEBUG\nprivate final class Marker {}\n#endif",
            "private final class Marker {".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "private final ↓class Marker {}",
            "final private ↓class Marker { }",
            "private final ↓class Marker {}; let instance = Marker()",
            "private final ↓class Marker {}\nextension Marker { func work() {} }",
        ])
    )
}

private extension EmptyPrivateFinalClassRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)

        override func visitPost(_ node: ClassDeclSyntax) {
            guard !node.hasError, node.attributes.isEmpty, node.classKeyword.presence == .present,
                  node.name.presence == .present, node.genericParameterClause == nil,
                  node.inheritanceClause == nil, node.genericWhereClause == nil,
                  let item = node.parent?.as(CodeBlockItemSyntax.self),
                  item.parent?.parent?.is(SourceFileSyntax.self) == true,
                  node.modifiers.count == 2, node.modifiers.allSatisfy({ $0.detail == nil }),
                  Set(node.modifiers.map(\.name.text)) == Set(["private", "final"]),
                  node.memberBlock.members.isEmpty, node.memberBlock.leftBrace.presence == .present,
                  node.memberBlock.rightBrace.presence == .present, !hasInternalComment(node) else { return }
            let start = node.memberBlock.leftBrace.endPositionBeforeTrailingTrivia.utf8Offset
            let end = node.memberBlock.rightBrace.positionAfterSkippingLeadingTrivia.utf8Offset
            guard start >= 0, start <= end, end <= bytes.count,
                  bytes[start..<end].allSatisfy({ $0 == 32 || $0 == 9 }) else { return }
            violations.append(node.classKeyword.positionAfterSkippingLeadingTrivia)
        }

        private func hasInternalComment(_ node: ClassDeclSyntax) -> Bool {
            guard let first = node.firstToken(viewMode: .sourceAccurate),
                  let last = node.lastToken(viewMode: .sourceAccurate) else { return true }
            return node.tokens(viewMode: .sourceAccurate).contains { token in
                (token.id != first.id && token.leadingTrivia.containsComments) ||
                    (token.id != last.id && token.trailingTrivia.containsComments)
            }
        }
    }
}
