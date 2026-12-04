import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct TaskCommentSeparatorRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "task_comment_separator",
        name: "Task Comment Separator",
        description: "Use an uppercase task marker, a colon, and a space before its description.",
        rationale: """
            A consistent prefix makes TODO and FIXME comments easier to search. This rule checks the start of \
            ordinary line comments. An optional parenthesized author can appear between the marker and the colon. \
            A description, when present, begins after an ASCII space. Projects can exclude generated files using \
            their SwiftLint configuration. MARK sections, documentation comments, and block comments are ignored.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "// TODO: add tests",
            "//FIXME(@alex-2): repair",
            "// TODO:",
            "// MARK: - Views",
            "// The TODO tracks later work",
            "// TODOList is a type",
            "/// TODO write an example",
            "/* FIXME later */",
            "let text = \"// TODO needs a colon\"",
        ]),
        triggeringExamples: #examples([
            "// ↓todo: add tests",
            "// ↓FixMe(alex): repair",
            "// ↓TODO add tests",
            "// ↓FIXME:repair",
            "// ↓TODO(alex) add tests",
            "// ↓TODO : add tests",
        ])
    )
}

private extension TaskCommentSeparatorRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: TokenSyntax) {
            check(node.leadingTrivia, offset: node.position)
            check(node.trailingTrivia, offset: node.endPositionBeforeTrailingTrivia)
        }

        private func check(_ trivia: Trivia, offset: AbsolutePosition) {
            var position = offset
            for piece in trivia {
                if case let .lineComment(comment) = piece, let index = malformedMarker(in: comment) {
                    violations.append(position.advanced(by: comment[..<index].utf8.count))
                }
                position += piece.sourceLength
            }
        }

        private func malformedMarker(in comment: String) -> String.Index? {
            let content = comment.dropFirst(2).drop(while: \.isWhitespace)
            let marker = content.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
            guard marker.allSatisfy(\.isASCII), ["TODO", "FIXME"].contains(marker.uppercased()) else { return nil }

            var suffix = content[marker.endIndex...]
            if suffix.first == "(", let end = suffix.firstIndex(of: ")") {
                suffix = suffix[suffix.index(after: end)...]
            }
            guard marker == marker.uppercased(), suffix.first == ":" else { return marker.startIndex }
            let description = suffix.dropFirst()
            return description.first == " " || description.allSatisfy(\.isWhitespace) ? nil : marker.startIndex
        }
    }
}
