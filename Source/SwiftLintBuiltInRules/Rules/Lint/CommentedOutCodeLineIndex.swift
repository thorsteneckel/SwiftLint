import SwiftSyntax

extension CommentedOutCodeRule {
    struct CommentLine {
        let line: Int
        let position: AbsolutePosition
        let text: String
    }
}

struct CommentedOutCodeLineIndex {
    private let lineStarts: [Int]
    private let linePrefixEnds: [Int]
    private let fileByteCount: Int

    init(_ bytes: [UInt8]) {
        var starts = [0]
        var prefixEnds: [Int] = []
        var firstNonWhitespace: Int?
        for (offset, byte) in bytes.enumerated() {
            if byte == 10 || byte == 13 {
                prefixEnds.append(firstNonWhitespace ?? offset)
                starts.append(offset + 1)
                firstNonWhitespace = nil
            } else if byte != 32, byte != 9, firstNonWhitespace == nil {
                firstNonWhitespace = offset
            }
        }
        prefixEnds.append(firstNonWhitespace ?? bytes.count)
        lineStarts = starts
        linePrefixEnds = prefixEnds
        fileByteCount = bytes.count
    }

    func isStandaloneComment(at position: AbsolutePosition) -> Bool {
        let offset = position.utf8Offset
        guard offset >= 0, offset <= fileByteCount else { return false }
        var lower = 0
        var upper = lineStarts.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if lineStarts[middle] <= offset {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower > 0 && offset <= linePrefixEnds[lower - 1]
    }
}
