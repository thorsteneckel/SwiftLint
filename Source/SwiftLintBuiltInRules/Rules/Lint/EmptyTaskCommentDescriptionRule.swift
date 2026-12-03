import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct EmptyTaskCommentDescriptionRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "empty_task_comment_description",
        name: "Empty Task Comment Description",
        description: "Require same-line text after selected task comment markers",
        rationale: """
            This optional project style checks ordinary `//` line comments whose first non-whitespace text is
            exactly the uppercase marker `TODO:` or `FIXME:`. It reports the marker only if the rest of that
            comment contains whitespace and no other text. Any non-whitespace text after the colon satisfies this
            syntactic check; it is not assessed as a meaningful description, ticket, or author.

            Following comment lines are not examined as a continuation: `// TODO:` is reported even if the next
            line describes the task. Markers without a colon, with an author, embedded later in prose, or using
            other capitalization are not checked. Documentation and block comments are not checked. Comments in
            all syntactically present conditional-compilation branches are inspected; macro output is not expanded.
            The existing `todo` rule reports TODO and FIXME markers generally and can also report the same comment.
            Configure the policies together to avoid unwanted overlap. No automatic correction is provided.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "// TODO: write a test",
            "// FIXME: #123",
            "// TODO",
            "// TODO(alex):",
            "// todo:",
            "// note TODO:",
            "// TODOS:",
            "/// TODO:",
            "/* TODO: */",
            "let text = \"// TODO:\"",
        ]),
        triggeringExamples: #examples([
            "// ↓TODO:",
            "//↓FIXME: \t",
            "let value = 1  // ↓TODO:",
            "// ↓TODO:\n// description on the next line",
        ])
    )
}

private extension EmptyTaskCommentDescriptionRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: TokenSyntax) {
            check(node.leadingTrivia, offset: node.position)
            check(node.trailingTrivia, offset: node.endPositionBeforeTrailingTrivia)
        }

        private func check(_ trivia: Trivia, offset: AbsolutePosition) {
            var position = offset
            for piece in trivia {
                if case let .lineComment(comment) = piece {
                    check(comment, offset: position)
                }
                position += piece.sourceLength
            }
        }

        private func check(_ comment: String, offset: AbsolutePosition) {
            let body = comment.unicodeScalars.dropFirst(2)
            guard let start = body.firstIndex(where: { !$0.properties.isWhitespace }) else { return }
            let content = body[start...]
            for marker in ["TODO:", "FIXME:"] where content.starts(with: marker.unicodeScalars) {
                guard content.dropFirst(marker.unicodeScalars.count).allSatisfy({ $0.properties.isWhitespace }) else {
                    return
                }
                violations.append(offset.advanced(by: comment[..<start].utf8.count))
                return
            }
        }
    }
}
