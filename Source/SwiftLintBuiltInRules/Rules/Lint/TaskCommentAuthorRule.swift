import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct TaskCommentAuthorRule: Rule {
    var configuration = TaskCommentAuthorConfiguration()

    private static let exampleConfiguration = ["markers": ["TODO", "FIXME"]]

    static let description = RuleDescription(
        identifier: "task_comment_author",
        name: "Task Comment Author",
        description: "Require a written handle in selected task comments",
        rationale: """
            This optional project policy checks ordinary `//` line comments whose first non-whitespace text is
            an enabled uppercase `TODO` or `FIXME` immediately followed by `:` or by a parenthesized handle and
            `:`. The `markers` list accepts `TODO` and `FIXME`; its empty default produces no findings. A handle
            by default may begin with `@`, followed by an ASCII letter and then ASCII letters, digits, underscores
            or hyphens.
            A missing or invalid handle in a selected form is reported at the marker.
            For example, `TODO(alex):` and `FIXME(@alex-2):` satisfy this written convention.

            This is a spelling check, not proof of identity, assignment or responsibility. Ticket-based assignment
            can be enabled using `ticket_patterns`, regular expressions matching the entire first token after the
            colon. `allowed_handles` restricts handles when nonempty; an optional `@` is ignored for comparison.
            `handle_pattern`, when nonempty, replaces the default handle spelling and must match the entire
            handle after removing one optional leading `@`. Lowercase markers, markers without the selected
            colon or closing parenthesis, documentation or block comments, continuation lines, and markers
            embedded in prose are
            outside its scope. A comment containing an example can still be checked. Conditional-compilation
            branches and comments written in macro arguments are checked as written; macro output is not expanded.
            The existing `todo` rule may also report the same comment. Configure policies together to avoid unwanted
            overlap. No automatic correction is provided.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "// TODO: no marker configured",
            "// TODO(alex): review".asExample(configuration: Self.exampleConfiguration),
            "// FIXME(@alice.1): review".asExample(configuration: [
                "markers": ["FIXME"],
                "handle_pattern": "alice[.][0-9]+",
            ]),
            "// TODO: ABC-1 review".asExample(configuration: [
                "markers": ["TODO"],
                "ticket_patterns": ["ABC-[0-9]+"],
            ]),
            "// FIXME(@alex-2): review".asExample(configuration: Self.exampleConfiguration),
            "// TODO(alex) review".asExample(configuration: Self.exampleConfiguration),
            "// note TODO: review".asExample(configuration: Self.exampleConfiguration),
            "/// TODO: review".asExample(configuration: Self.exampleConfiguration),
            "/* TODO: review */".asExample(configuration: Self.exampleConfiguration),
        ]),
        triggeringExamples: #examples([
            "// ↓TODO: review".asExample(configuration: Self.exampleConfiguration),
            "// ↓FIXME(): review".asExample(configuration: Self.exampleConfiguration),
            "// ↓TODO(@): review".asExample(configuration: Self.exampleConfiguration),
            "// ↓TODO(é): review".asExample(configuration: Self.exampleConfiguration),
        ])
    )
}

private extension TaskCommentAuthorRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var ticketRegexes = configuration.ticketPatterns.compactMap {
            try? NSRegularExpression(pattern: "\\A(?:\($0))\\z")
        }
        private lazy var handleRegex: NSRegularExpression? = configuration.handlePattern.isEmpty ? nil :
            try? NSRegularExpression(pattern: "\\A(?:\(configuration.handlePattern))\\z")

        override func visitPost(_ node: TokenSyntax) {
            guard !configuration.markers.isEmpty else { return }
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
            for marker in configuration.markers where content.starts(with: marker.rawValue.unicodeScalars) {
                let rest = content.dropFirst(marker.rawValue.unicodeScalars.count)
                if rest.first?.value == 58 {
                    guard !hasTicket(rest.dropFirst()) else { return }
                    violations.append(offset.advanced(by: comment[..<start].utf8.count))
                    return
                }
                guard rest.first?.value == 40 else { return }
                let afterOpening = rest.dropFirst()
                guard let close = afterOpening.firstIndex(where: { $0.value == 41 }) else { return }
                let afterClose = afterOpening.index(after: close)
                guard afterClose < afterOpening.endIndex, afterOpening[afterClose].value == 58 else { return }
                let description = afterOpening[afterOpening.index(after: afterClose)...]
                guard !isValidHandle(afterOpening[..<close]), !hasTicket(description) else { return }
                violations.append(offset.advanced(by: comment[..<start].utf8.count))
                return
            }
        }

        private func isValidHandle(_ handle: some Collection<Unicode.Scalar>) -> Bool {
            let name = handle.first?.value == 64 ? handle.dropFirst() : handle[...]
            let normalized = String(String.UnicodeScalarView(name))
            guard !normalized.isEmpty else { return false }
            if let handleRegex {
                guard handleRegex.firstMatch(in: normalized, range: NSRange(normalized.startIndex..., in: normalized))
                    != nil else { return false }
            } else {
                guard let first = name.first, isASCIILetter(first.value) else { return false }
                guard name.dropFirst().allSatisfy({
                    isASCIILetter($0.value) || (48...57).contains($0.value) || $0.value == 45 || $0.value == 95
                }) else { return false }
            }
            return configuration.allowedHandles.isEmpty || configuration.allowedHandles.contains {
                ($0.hasPrefix("@") ? String($0.dropFirst()) : $0) == normalized
            }
        }

        private func hasTicket(_ text: some Collection<Unicode.Scalar>) -> Bool {
            let token = text.drop(while: \.properties.isWhitespace).prefix { !$0.properties.isWhitespace }
            let value = String(String.UnicodeScalarView(token))
            let range = NSRange(value.startIndex..., in: value)
            guard range.length > 0 else { return false }
            return ticketRegexes.contains { regex in
                guard let match = regex.firstMatch(in: value, range: range) else { return false }
                return match.range == range
            }
        }

        private func isASCIILetter(_ scalar: UInt32) -> Bool {
            (65...90).contains(scalar) || (97...122).contains(scalar)
        }
    }
}
