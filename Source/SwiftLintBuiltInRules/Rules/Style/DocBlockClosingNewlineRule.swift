import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DocBlockClosingNewlineRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "doc_block_closing_newline",
        name: "Documentation Block Closing Newline",
        description: "Review multiline documentation blocks with a closing marker after content",
        rationale: """
            A project that uses `/** ... */` documentation blocks may prefer the closing `*/` on a line of its
            own. This optional advisory checks multiline documentation block comments whose closing marker follows
            non-whitespace content on the same line. Single-line documentation blocks, ordinary block comments,
            `///` comments, nested block comments, license-like comments, and unterminated comments are not checked.

            Documentation layout can affect Markdown rendering, and some projects prefer `///` comments instead.
            The rule does not move or remove comment text and provides no automatic correction; coordinate this
            style with the project's formatter and documentation conventions.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "/** Summary. */\nfunc work() {}",
            "/**\n Summary.\n */\nfunc work() {}",
            "/**\r\n Summary.\r\n */\nfunc work() {}",
            "/*\n Ordinary comment. */\nfunc work() {}",
            "/// Summary.\nfunc work() {}",
            "/**\n Nested /* block */ content. */\nfunc work() {}",
            "/**\n Copyright 2026 Example. */\nfunc work() {}",
            "let text = \"/** comment */\"",
            "/**\n Unterminated".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "/**\n Summary. ↓*/\nfunc work() {}",
            "/** Summary.\n Details. ↓*/\nfunc work() {}",
            "/**\n * Summary. ↓*/\nstruct S {}",
            "/**\n One ↓*/\nfunc a() {}\n/**\n Two ↓*/\nfunc b() {}",
            "let emoji = \"😀\"\n/**\n Summary. ↓*/\nfunc work() {}"
                .asExample(testWrappingInString: false),
        ]).skipWrappingInCommentTests()
    )
}

private extension DocBlockClosingNewlineRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: TokenSyntax) {
            check(node.leadingTrivia, offset: node.position)
            check(node.trailingTrivia, offset: node.endPositionBeforeTrailingTrivia)
        }

        private func check(_ trivia: Trivia, offset: AbsolutePosition) {
            var position = offset
            for piece in trivia {
                if case let .docBlockComment(comment) = piece {
                    check(comment: comment, offset: position)
                }
                position += piece.sourceLength
            }
        }

        private func check(comment: String, offset: AbsolutePosition) {
            let lowercase = comment.lowercased()
            guard !["copyright", "license", "spdx", "all rights reserved", "©"].contains(where: lowercase.contains)
            else { return }
            let bytes = Array(comment.utf8)
            guard bytes.count >= 5, bytes.starts(with: [47, 42, 42]), bytes.suffix(2).elementsEqual([42, 47])
            else { return }
            let beforeClosing = bytes[..<(bytes.count - 2)]
            let interior = bytes[2..<(bytes.count - 2)]
            guard !zip(interior, interior.dropFirst()).contains(where: { $0.0 == 47 && $0.1 == 42 }),
                  let lastLineBreak = beforeClosing.lastIndex(where: { $0 == 10 || $0 == 13 }) else { return }
            let prefix = bytes[(lastLineBreak + 1)..<(bytes.count - 2)]
            guard let closingLine = String(bytes: prefix, encoding: .utf8),
                  !closingLine.allSatisfy(\.isWhitespace) else { return }
            violations.append(offset.advanced(by: bytes.count - 2))
        }
    }
}
