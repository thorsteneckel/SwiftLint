import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct TaskCommentMarkerRule: Rule {
    var configuration = TaskCommentMarkerConfiguration()

    static let description = RuleDescription(
        identifier: "task_comment_marker",
        name: "Task Comment Marker",
        description: "Use a configured marker for task comments",
        rationale: """
            A project may choose which task markers to use. This optional advisory recognizes `TODO`, `FIXME`,
            and `XXX` without regard to case at the start of comment text or a whitespace-delimited `//` section.
            In block comments it also checks each line and nested `/*` comments. Markers need not have
            a colon and can include an author, for example `FIXME(alex)`. The default `allowed_markers` list
            contains `TODO`; projects can permit any combination of the three markers. Strings and markers embedded
            in ordinary prose are not checked. The rule does not check task descriptions, tickets, or authors and
            provides no correction. The existing `todo` rule separately reports unresolved TODOs and FIXMEs, so
            projects should coordinate its configuration to avoid overlapping diagnostics.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "// TODO: review",
            "// FIXME: repair".asExample(configuration: ["allowed_markers": ["TODO", "FIXME"]]),
            "// XXX: revisit".asExample(configuration: ["allowed_markers": ["TODO", "XXX"]]),
            "// note FIXME: later",
            "// FIXMEX: explanation",
            "// FIXME2: explanation",
            "// FIXME_name: explanation",
            "// FIXMÉ: explanation",
            "// see https://fixme.example for details",
            "// see https://example.com//fixme/path",
            "let text = \"// FIXME: string\"",
        ]),
        triggeringExamples: #examples([
            "// ↓FIXME: repair",
            "//↓XXX: revisit",
            "// \t↓XXX: revisit".asExample(testWrappingInString: false),
            "// ↓fixme(alex): repair",
            "// ↓XXX (alex): revisit",
            "//↓FIXME explanation",
            "// note // ↓FIXME: repair",
            "/// ↓FIXME: documentation",
            "//// ↓FIXME: banner",
            "/* ↓FIXME: block */",
            "/*\n * ↓XXX: block line\n */",
            "/* outer /* ↓FIXME: nested */ */",
            "/*** ↓FIXME: documentation */",
            "// ↓TODO: review".asExample(configuration: ["allowed_markers": ["FIXME"]]),
            "// ↓FIXME: repair".asExample(configuration: ["allowed_markers": [] as [String]]),
            "#if DEBUG\n// ↓FIXME: first\n#else\n// ↓XXX: second\n#endif",
            "let emoji = \"😀\" // ↓FIXME: repair".asExample(testWrappingInString: false),
        ]).skipWrappingInCommentTests()
    )
}

private extension TaskCommentMarkerRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: TokenSyntax) {
            check(node.leadingTrivia, offset: node.position)
            check(node.trailingTrivia, offset: node.endPositionBeforeTrailingTrivia)
        }

        private func check(_ trivia: Trivia, offset: AbsolutePosition) {
            var position = offset
            for piece in trivia {
                switch piece {
                case .lineComment(let comment), .docLineComment(let comment):
                    check(comment: comment, offset: position, block: false)
                case .blockComment(let comment), .docBlockComment(let comment):
                    check(comment: comment, offset: position, block: true)
                default:
                    break
                }
                position += piece.sourceLength
            }
        }

        private func check(comment: String, offset: AbsolutePosition, block: Bool) {
            let bytes = Array(comment.utf8)
            var lineStart = 2  // Skip the opening // or /*.
            while lineStart < bytes.count {
                var lineEnd = lineStart
                while lineEnd < bytes.count, bytes[lineEnd] != 10, bytes[lineEnd] != 13 {
                    lineEnd += 1
                }
                var sectionStart = lineStart
                if block {
                    while sectionStart < lineEnd, bytes[sectionStart] == 32 || bytes[sectionStart] == 9 {
                        sectionStart += 1
                    }
                    if sectionStart < lineEnd, bytes[sectionStart] == 42 {
                        sectionStart += 1
                    }
                }
                checkSections(bytes, start: sectionStart, end: lineEnd, offset: offset, block: block)
                lineStart = lineEnd
                while lineStart < bytes.count, bytes[lineStart] == 10 || bytes[lineStart] == 13 {
                    lineStart += 1
                }
            }
        }

        private func checkSections(_ bytes: [UInt8], start: Int, end: Int, offset: AbsolutePosition, block: Bool) {
            var sectionStart = start
            while sectionStart < end {
                var index = sectionStart
                while index < end, bytes[index] == 32 || bytes[index] == 9 || bytes[index] == 47 ||
                    (block && bytes[index] == 42) {
                    index += 1
                }
                guard let text = String(bytes: bytes[index..<end], encoding: .utf8) else { return }
                let word = String(text.prefix { $0.isLetter || $0.isNumber || $0 == "_" }).uppercased()
                check(word: word, offset: offset.advanced(by: index))

                guard let next = (index..<end).first(where: { position in
                    guard bytes[position] == 47, position + 1 < end else { return false }
                    if block, bytes[position + 1] == 42 {
                        return true
                    }
                    return bytes[position + 1] == 47 && position > start &&
                        (bytes[position - 1] == 32 || bytes[position - 1] == 9)
                }) else { return }
                sectionStart = next + 2
            }
        }

        private func check(word: String, offset: AbsolutePosition) {
            for marker in TaskCommentMarkerConfiguration.Marker.allCases {
                guard word == marker.rawValue else { continue }
                if !configuration.allowedMarkers.contains(marker) {
                    violations.append(offset)
                }
                return
            }
        }
    }
}
