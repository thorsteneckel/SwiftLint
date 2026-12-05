import Foundation
import SwiftSyntax

struct CommentedOutCodeGroupLimits {
    private struct Group {
        let start: Int
        var end: Int
        var lastLine: Int
        var lines: Int
        var bytes: Int
        var mayContainLiteral: Bool
        var oversized: Bool { lines > 40 || bytes > 8192 }
    }

    private var oversized: [ClosedRange<Int>] = []
    private var safeDirectiveOffsets: Set<Int> = []
    private var group: Group?

    init(
        _ node: SourceFileSyntax,
        lineIndex: CommentedOutCodeLineIndex,
        lineNumber: (AbsolutePosition) -> Int
    ) {
        for token in node.tokens(viewMode: .sourceAccurate) {
            inspect(token.leadingTrivia, at: token.position, lineIndex: lineIndex, lineNumber: lineNumber)
            inspect(
                token.trailingTrivia,
                at: token.endPositionBeforeTrailingTrivia,
                lineIndex: lineIndex,
                lineNumber: lineNumber
            )
        }
        finishGroup()
    }

    func contains(_ position: AbsolutePosition) -> Bool {
        let offset = position.utf8Offset
        var lower = 0
        var upper = oversized.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if oversized[middle].lowerBound <= offset {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower > 0 && oversized[lower - 1].contains(offset)
    }

    func isSafeDirective(at position: AbsolutePosition) -> Bool {
        safeDirectiveOffsets.contains(position.utf8Offset)
    }

    static func literalLineIndexes(in source: String, tree: SourceFileSyntax) -> Set<Int> {
        let ranges = tree.tokens(viewMode: .sourceAccurate).compactMap { token -> Range<Int>? in
            switch token.tokenKind {
            case .stringSegment, .regexLiteralPattern:
                let start = token.positionAfterSkippingLeadingTrivia.utf8Offset
                return start..<token.endPositionBeforeTrailingTrivia.utf8Offset
            default:
                return nil
            }
        }
        var offset = 0
        var result: Set<Int> = []
        for (index, line) in source.components(separatedBy: "\n").enumerated() {
            let leading = line.utf8.prefix { $0 == 32 || $0 == 9 }.count
            if ranges.contains(where: { $0.contains(offset + leading) }) {
                result.insert(index)
            }
            offset += line.utf8.count + 1
        }
        return result
    }

    private mutating func inspect(
        _ trivia: Trivia,
        at start: AbsolutePosition,
        lineIndex: CommentedOutCodeLineIndex,
        lineNumber: (AbsolutePosition) -> Int
    ) {
        var position = start
        for piece in trivia {
            switch piece {
            case .lineComment(let comment) where lineIndex.isStandaloneComment(at: position) &&
                isStandaloneDirective(comment) && canSafelySeparateDirective(at: lineNumber(position)):
                finishGroup()
                safeDirectiveOffsets.insert(position.utf8Offset)
            case .lineComment(let comment) where lineIndex.isStandaloneComment(at: position):
                let line = lineNumber(position)
                if let group, group.lastLine + 1 != line {
                    finishGroup()
                }
                if group == nil {
                    group = Group(
                        start: position.utf8Offset, end: position.utf8Offset,
                        lastLine: line, lines: 0, bytes: 0, mayContainLiteral: false
                    )
                }
                if var current = group {
                    let length = comment.utf8.prefix(8195).count
                    if !current.oversized {
                        current.bytes += (current.lines == 0 ? 0 : 1) + max(0, length - 2)
                        current.lines += 1
                    }
                    if !current.mayContainLiteral {
                        current.mayContainLiteral = length > 8194 || comment.utf8.dropFirst(2)
                            .contains { $0 == 34 || $0 == 35 || $0 == 47 }
                    }
                    current.lastLine = line
                    current.end = position.utf8Offset
                    group = current
                }
            case .lineComment, .blockComment, .docLineComment, .docBlockComment:
                finishGroup()
            default:
                break
            }
            position += piece.sourceLength
        }
    }

    private func isStandaloneDirective(_ comment: String) -> Bool {
        comment.utf8.dropFirst(2).drop { $0 == 32 || $0 == 9 }.starts(with: "swiftlint:".utf8)
    }

    private func canSafelySeparateDirective(at line: Int) -> Bool {
        guard let group, group.lastLine + 1 == line else { return true }
        return !group.mayContainLiteral
    }

    private mutating func finishGroup() {
        if let group, group.oversized {
            oversized.append(group.start...group.end)
        }
        group = nil
    }
}
