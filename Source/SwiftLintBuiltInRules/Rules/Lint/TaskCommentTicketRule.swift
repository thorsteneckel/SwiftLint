import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct TaskCommentTicketRule: Rule {
    var configuration = TaskCommentTicketConfiguration()

    private static let exampleConfiguration = ["ticket_prefixes": ["ABC"]]

    static let description = RuleDescription(
        identifier: "task_comment_ticket",
        name: "Task Comment Ticket",
        description: "Require a configured ticket identifier in selected task comments",
        rationale: """
            This optional project policy checks ordinary `//` line comments whose first non-whitespace text is
            uppercase `TODO` or `FIXME`, optionally with a parenthesized author, followed by a colon.
            When a ticket prefix or URL pattern is configured, the first whitespace-delimited token after the
            colon must either contain a configured prefix, a hyphen, and one or more ASCII digits (for example
            `ABC-123`), or match a configured `ticket_url_patterns` regular expression in its entirety. Prefixes
            must start with an uppercase ASCII letter and contain only uppercase ASCII letters or digits. Empty
            prefix and URL pattern lists produce no findings.

            This check recognizes spelling only; it does not contact a tracker or establish that a ticket exists.
            A bracketed token does not match a prefix, but a configured pattern can accept it. Lowercase markers,
            documentation or block comments, continuation lines, and markers embedded later in prose are not
            inspected. A comment
            containing an example can still be checked as a task comment. Conditional-compilation branches are
            inspected as written; macro output is not expanded. The existing `todo` rule may also report the same
            comment. Configure the policies together to avoid unwanted overlap. No automatic correction is provided.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "// TODO: no tracker configured",
            "// TODO: ABC-123 fix this".asExample(configuration: Self.exampleConfiguration),
            "// TODO(@alex): https://tracker.example/12".asExample(
                configuration: ["ticket_url_patterns": ["https://tracker[.]example/[0-9]+"]]),
            "// FIXME: ABC-0".asExample(configuration: Self.exampleConfiguration),
            "// TODO(alex): ABC-123".asExample(configuration: Self.exampleConfiguration),
            "/// TODO: missing".asExample(configuration: Self.exampleConfiguration),
            "/* TODO: missing */".asExample(configuration: Self.exampleConfiguration),
            "let text = \"// TODO: missing\"".asExample(configuration: Self.exampleConfiguration),
        ]),
        triggeringExamples: #examples([
            "// ↓TODO: fix this".asExample(configuration: Self.exampleConfiguration),
            "// ↓FIXME:".asExample(configuration: Self.exampleConfiguration),
            "// ↓TODO: ABC-123x".asExample(configuration: Self.exampleConfiguration),
            "// ↓TODO: https://example.com/issues/123".asExample(configuration: Self.exampleConfiguration),
        ])
    )
}

private extension TaskCommentTicketRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var urlRegexes = configuration.ticketURLPatterns.compactMap {
            try? NSRegularExpression(pattern: "\\A(?:\($0))\\z")
        }

        override func visitPost(_ node: TokenSyntax) {
            guard !configuration.ticketPrefixes.isEmpty || !configuration.ticketURLPatterns.isEmpty else { return }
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
            for marker in ["TODO", "FIXME"] where content.starts(with: marker.unicodeScalars) {
                var remainder = content.dropFirst(marker.unicodeScalars.count)
                if remainder.first?.value == 40 {
                    guard let close = remainder.firstIndex(where: { $0.value == 41 }) else { return }
                    remainder = remainder[remainder.index(after: close)...]
                }
                guard remainder.first?.value == 58 else { return }
                remainder = remainder.dropFirst().drop(while: \.properties.isWhitespace)
                let token = remainder.prefix { !$0.properties.isWhitespace }
                guard !hasValidTicket(token) else { return }
                violations.append(offset.advanced(by: comment[..<start].utf8.count))
                return
            }
        }

        private func hasValidTicket(_ token: some Collection<Unicode.Scalar>) -> Bool {
            let text = String(String.UnicodeScalarView(token))
            let range = NSRange(text.startIndex..., in: text)
            if urlRegexes.contains(where: { regex in
                guard let match = regex.firstMatch(in: text, range: range) else { return false }
                return match.range == range && range.length > 0
            }) {
                return true
            }
            return configuration.ticketPrefixes.contains { prefix in
                let expected = "\(prefix)-".unicodeScalars
                guard token.starts(with: expected) else { return false }
                let digits = token.dropFirst(expected.count)
                return !digits.isEmpty && digits.allSatisfy { (48...57).contains($0.value) }
            }
        }
    }
}
