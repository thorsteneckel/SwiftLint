import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct CommentSentenceCapitalizationRule: Rule {
    var configuration = ProseSentenceConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "comment_sentence_capitalization",
        name: "Comment Sentence Capitalization",
        description: "Capitalize the beginning of a complete prose sentence in a comment",
        rationale: """
            Select the comment language with `language: en` or `de`. The rule recognizes common sentence
            openings in plain line and block comments, including sentences continued on adjacent lines.
            Use `allowed_starts` to preserve project-specific terminology. Code samples, indented text,
            documentation comments, list fragments and names such as iOS have their own conventions.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "// This reads the value.\nlet value = 0",
            "// iOS reads the value.",
            "// the cache",
            "// - this entry is optional.",
            "// See the comments about\n// this value.",
            "// ```swift\n// this sample stays unchanged.\n// ```",
            "// https://example.org",
            "/// this is a documentation summary.\nlet value = 0",
        ]),
        triggeringExamples: #examples([
            "// ↓this reads the value.\nlet value = 0",
            "let value = 0 // ↓the default is zero.",
            "/* ↓returns the selected\n * value. */",
        ])
    )
}

private extension CommentSentenceCapitalizationRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private var sentence = [CommentProseLine]()
        private var fence: Substring?
        private var lineBreaks = 0

        override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
            for token in node.tokens(viewMode: .sourceAccurate) {
                inspect(token.leadingTrivia, startingAt: token.position)
                if token.tokenKind != .endOfFile {
                    endGroup()
                }
                inspect(token.trailingTrivia, startingAt: token.endPositionBeforeTrailingTrivia)
            }
            return .skipChildren
        }

        private func inspect(_ trivia: Trivia, startingAt start: AbsolutePosition) {
            var position = start
            for piece in trivia {
                defer { position += piece.sourceLength }
                switch piece {
                case let .lineComment(comment) where !comment.hasPrefix("///"):
                    if let directive = comment.range(of: "swiftlint:") {
                        let command = Command(
                            commandString: String(comment[directive.lowerBound...]), line: 0, range: 0..<0
                        )
                        if command.action != .invalid, command.modifier != .invalid, !command.ruleIdentifiers.isEmpty {
                            endGroup()
                            continue
                        }
                    }
                    append(CommentProseLine(comment.dropFirst(2), start: position))
                    lineBreaks = 0
                case let .blockComment(comment) where !comment.hasPrefix("/**"):
                    endGroup()
                    for line in CommentProseLine.block(comment, prefixLength: 2, start: position) {
                        append(line)
                    }
                    endGroup()
                case let .newlines(count), let .carriageReturns(count), let .carriageReturnLineFeeds(count):
                    lineBreaks += count
                    if lineBreaks > 1 {
                        endGroup()
                    }
                case .spaces, .tabs: break
                default: endGroup()
                }
            }
        }

        private func append(_ line: CommentProseLine) {
            let text = line.content
            let trimmed = line.text.drop(while: \.isWhitespace)
            if let marker = trimmed.first, marker == "`" || marker == "~" {
                let delimiter = trimmed.prefix { $0 == marker }
                if delimiter.count >= 3 {
                    if let current = fence {
                        if marker == current.first, delimiter.count >= current.count,
                           trimmed.dropFirst(delimiter.count).allSatisfy(\.isWhitespace) {
                            fence = nil
                        }
                    } else {
                        fence = delimiter
                    }
                    sentence.removeAll()
                    return
                }
            }
            guard fence == nil else { return }
            if text.isEmpty {
                sentence.removeAll()
                return
            }
            sentence.append(line)
            if let last = text.last, ".!?".contains(last) {
                let prose = sentence.map(\.content).joined(separator: " ")
                if let first = sentence.first, configuration.hasLowercaseStart(prose) {
                    violations.append(first.position)
                }
                sentence.removeAll()
            }
        }

        private func endGroup() {
            sentence.removeAll()
            lineBreaks = 0
            fence = nil
        }
    }
}
