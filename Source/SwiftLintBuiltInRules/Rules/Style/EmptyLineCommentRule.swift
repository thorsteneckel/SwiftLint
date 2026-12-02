import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct EmptyLineCommentRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "empty_line_comment",
        name: "Empty Line Comment",
        description: "Review empty ordinary line comments",
        rationale: """
            An empty ordinary `//` comment can be accidental or an intentional separator. This optional advisory
            reports a `//` comment whose remaining text is whitespace only. An empty comment is skipped when
            another comment occurs on the same line; a standalone empty comment is also skipped next to a comment
            on the preceding or following line. This preserves common comment margins and paragraph separators.
            Documentation comments, block comments, slash banners, and text inside strings are not reported.
            This is a syntactic policy, not a judgment about intent, and no comment is automatically removed.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "// A useful comment",
            "///",
            "/// Description\n///\n/// More detail",
            "//// A separator",
            "////////////////",
            "/* */",
            "// Header\n//\n// Details",
            "//\n// Header",
            "/* Header */\n//",
            "let text = \"//\"",
            "// swiftlint:disable:next empty_line_comment",
        ]),
        triggeringExamples: #examples([
            "↓//".asExample(testMultiByteOffsets: false),
            "↓//   ".asExample(testMultiByteOffsets: false),
            "let value = 1 ↓//",
            "let value = 1 ↓//\t".asExample(testWrappingInString: false),
            "let first = 1\n↓//\nlet second = 2".asExample(testMultiByteOffsets: false),
            "let text = \"😀\"; ↓//".asExample(testWrappingInString: false),
        ]).skipDisableCommandTests()
    )
}

private extension EmptyLineCommentRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private struct Candidate {
            let position: AbsolutePosition
            let line: Int
            let isStandalone: Bool
        }

        private var commentCounts: [Int: Int] = [:]
        private var candidates: [Candidate] = []
        private lazy var sourceLines = locationConverter.sourceLines

        override func visitPost(_ node: TokenSyntax) {
            collect(node.leadingTrivia, offset: node.position)
            collect(node.trailingTrivia, offset: node.endPositionBeforeTrailingTrivia)
        }

        override func visitPost(_: SourceFileSyntax) {
            for candidate in candidates {
                if commentCounts[candidate.line, default: 0] > 1 || (candidate.isStandalone && (
                    commentCounts[candidate.line - 1, default: 0] > 0 ||
                        commentCounts[candidate.line + 1, default: 0] > 0
                )) {
                    continue
                }
                violations.append(candidate.position)
            }
        }

        private func collect(_ trivia: Trivia, offset: AbsolutePosition) {
            var position = offset
            for piece in trivia {
                switch piece {
                case .lineComment(let comment):
                    recordComment(piece, at: position)
                    if comment.hasPrefix("//"), comment.dropFirst(2).allSatisfy(\.isWhitespace) {
                        let location = locationConverter.location(for: position)
                        guard location.line > 0, location.line <= sourceLines.count, location.column > 0 else { break }
                        let prefixBytes = sourceLines[location.line - 1].utf8.prefix(location.column - 1)
                        let prefix = String(decoding: prefixBytes, as: UTF8.self)
                        let indentation = location.line == 1 && prefix.hasPrefix("\u{FEFF}")
                            ? prefix.dropFirst() : prefix[...]
                        let standalone = indentation.allSatisfy(\.isWhitespace)
                        candidates.append(Candidate(position: position, line: location.line, isStandalone: standalone))
                    }
                case .docLineComment, .blockComment, .docBlockComment:
                    recordComment(piece, at: position)
                default:
                    break
                }
                position += piece.sourceLength
            }
        }

        private func recordComment(_ piece: TriviaPiece, at position: AbsolutePosition) {
            let start = locationConverter.location(for: position).line
            let length = piece.sourceLength.utf8Length
            guard length > 0 else { return }
            let end = locationConverter.location(for: position.advanced(by: length - 1)).line
            guard start > 0, end >= start else { return }
            for line in start...end {
                commentCounts[line, default: 0] += 1
            }
        }
    }
}
