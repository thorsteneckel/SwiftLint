import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct MultilineBlockCommentStyleRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "multiline_block_comment_style",
        name: "Multiline Block Comment Style",
        description: "Review standalone ordinary multiline block comments",
        rationale: """
            This optional project-style advisory reports standalone ordinary block comments containing a physical
            line break. Only spaces or tabs may appear outside the comment on its opening and closing lines. A
            comment before the first non-shebang source token is treated as a file header and skipped; a comment
            after an import or other token is not necessarily a header under this definition.

            Documentation blocks, nested or unterminated blocks, Playground markers, and comments containing
            selected license or tool-directive markers are skipped. These exclusions are heuristics and do not
            recognize every license, generated-code convention, or tool directive. The check does not establish
            whether a comment is prose, code, or appropriate for another comment form. Projects should coordinate
            this optional policy with their formatter and exclusions. No correction is offered: converting block
            comments can change behavior, including activation of previously inert line-comment directives.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "/*\n Header.\n*/\nlet value = 1",
            "#!/usr/bin/env swift\n/*\n Header.\n*/\nlet value = 1".asExample(testMultiByteOffsets: false),
            "let value = 1\n/* Single line. */",
            "let value = /*\n inline\n */ 1",
            "let value = 1\n/**\n Documentation.\n */",
            "let value = 1\n/*\n outer /* nested */ text\n */",
            "let value = 1\n/*\n Copyright 2026 Example.\n */",
            "let value = 1\n/*:\n Playground prose.\n */",
            "let value = 1\n/*\n swiftlint:disable all\n */",
            "let text = \"/* not a comment */\"",
        ]),
        triggeringExamples: #examples([
            "let value = 1\n↓/*\n A note.\n */",
            "let value = 1\n↓/* First line.\n Second line. */",
            "let value = 1\n↓/*\n * One.\n * Two.\n */\nlet next = 2",
        ]).skipWrappingInCommentTests()
    )
}

private extension MultilineBlockCommentStyleRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)
        private lazy var firstCodeOffset: Int? = file.syntaxTree.tokens(viewMode: .sourceAccurate)
            .first { token in
                if case .shebang = token.tokenKind {
                    return false
                }
                return token.tokenKind != .endOfFile
            }?.positionAfterSkippingLeadingTrivia.utf8Offset

        override func visitPost(_ node: TokenSyntax) {
            check(node.leadingTrivia, offset: node.position)
            check(node.trailingTrivia, offset: node.endPositionBeforeTrailingTrivia)
        }

        private func check(_ trivia: Trivia, offset: AbsolutePosition) {
            var position = offset
            for piece in trivia {
                if case let .blockComment(comment) = piece {
                    check(comment, offset: position)
                }
                position += piece.sourceLength
            }
        }

        private func check(_ comment: String, offset: AbsolutePosition) {
            let commentBytes = Array(comment.utf8)
            let start = offset.utf8Offset
            guard let firstCodeOffset, start > firstCodeOffset, start >= 0,
                  commentBytes.count >= 4, commentBytes.starts(with: [47, 42]),
                  commentBytes.suffix(2).elementsEqual([42, 47]),
                  !commentBytes.starts(with: [47, 42, 42]),
                  !commentBytes.starts(with: [47, 42, 58]),
                  !commentBytes.starts(with: [47, 42, 35]),
                  commentBytes.contains(where: isLineBreak) else { return }
            let end = start + commentBytes.count
            guard end <= bytes.count, bytes[start..<end].elementsEqual(commentBytes) else { return }
            let interior = commentBytes[2..<(commentBytes.count - 2)]
            guard !zip(interior, interior.dropFirst()).contains(where: { $0.0 == 47 && $0.1 == 42 }),
                  !hasExcludedMarker(comment), isStandalone(start: start, end: end) else { return }
            violations.append(offset)
        }

        private func hasExcludedMarker(_ comment: String) -> Bool {
            let lowercase = comment.lowercased()
            return [
                "copyright",
                "license",
                "spdx",
                "all rights reserved",
                "©",
                "swiftlint:",
                "swift-format",
                "swiftformat:",
                "sourcery:",
                "clang-format",
                "#-",
            ]
                .contains(where: lowercase.contains)
        }

        private func isStandalone(start: Int, end: Int) -> Bool {
            var lineStart = start
            while lineStart > 0, !isLineBreak(bytes[lineStart - 1]) {
                lineStart -= 1
            }
            var lineEnd = end
            while lineEnd < bytes.count, !isLineBreak(bytes[lineEnd]) {
                lineEnd += 1
            }
            return bytes[lineStart..<start].allSatisfy(isIndentation) &&
                bytes[end..<lineEnd].allSatisfy(isIndentation)
        }

        private func isLineBreak(_ byte: UInt8) -> Bool { byte == 10 || byte == 13 }

        private func isIndentation(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 }
    }
}
