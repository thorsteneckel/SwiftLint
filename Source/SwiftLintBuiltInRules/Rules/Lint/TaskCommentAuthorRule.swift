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
            may begin with `@`, followed by an ASCII letter and then ASCII letters, digits, underscores or hyphens.
            A missing, empty, non-ASCII or otherwise invalid handle in a selected form is reported at the marker.
            For example, `TODO(alex):` and `FIXME(@alex-2):` satisfy this written convention.

            This is a spelling check, not proof of identity, assignment or responsibility. Ticket-based assignment
            is not an alternative in this check. Lowercase markers, markers without the selected colon or closing
            parenthesis, documentation or block comments, continuation lines, and markers embedded in prose are
            outside its scope. A comment containing an example can still be checked. Conditional-compilation
            branches and comments written in macro arguments are checked as written; macro output is not expanded.
            The existing `todo` rule may also report the same comment. Configure policies together to avoid unwanted
            overlap. No automatic correction is provided.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "// TODO: no marker configured",
            "// TODO(alex): review".asExample(configuration: Self.exampleConfiguration),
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
                    violations.append(offset.advanced(by: comment[..<start].utf8.count))
                    return
                }
                guard rest.first?.value == 40 else { return }
                let afterOpening = rest.dropFirst()
                guard let close = afterOpening.firstIndex(where: { $0.value == 41 }) else { return }
                let afterClose = afterOpening.index(after: close)
                guard afterClose < afterOpening.endIndex, afterOpening[afterClose].value == 58 else { return }
                guard !isValidHandle(afterOpening[..<close]) else { return }
                violations.append(offset.advanced(by: comment[..<start].utf8.count))
                return
            }
        }

        private func isValidHandle(_ handle: some Collection<Unicode.Scalar>) -> Bool {
            let name = handle.first?.value == 64 ? handle.dropFirst() : handle[...]
            guard let first = name.first, isASCIILetter(first.value) else { return false }
            return name.dropFirst().allSatisfy {
                isASCIILetter($0.value) || (48...57).contains($0.value) || $0.value == 45 || $0.value == 95
            }
        }

        private func isASCIILetter(_ scalar: UInt32) -> Bool {
            (65...90).contains(scalar) || (97...122).contains(scalar)
        }
    }
}
