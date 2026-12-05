import Foundation
import SwiftSyntax

extension CompiledDocComment {
    struct Line {
        let text: String
        let contentStart: AbsolutePosition
        let end: AbsolutePosition
        let group: Int
    }

    /// Preserves source byte positions while removing line and block documentation delimiters.
    var lines: [Line] {
        comments.enumerated().flatMap { index, piece -> [Line] in
            let bytes = Array(piece.text.utf8)
            let block = piece.text.hasPrefix("/**")
            let limit = bytes.count - (block ? 2 : 0)
            guard limit >= 3 else { return [] }
            var lower = 3
            var lines = [Line]()
            while lower <= limit {
                var end = lower
                while end < limit, bytes[end] != 10, bytes[end] != 13 {
                    end += 1
                }
                var start = lower
                while start < end, bytes[start] == 32 || bytes[start] == 9 {
                    start += 1
                }
                if block, lower != 3, start < end, bytes[start] == 42 {
                    start += 1
                    while start < end, bytes[start] == 32 || bytes[start] == 9 {
                        start += 1
                    }
                }
                let text = String(bytes: bytes[start..<end], encoding: .utf8) ?? ""
                lines.append(Line(text: text.trimmingCharacters(in: .whitespaces),
                                  contentStart: piece.start.advanced(by: start),
                                  end: piece.start.advanced(by: end), group: block ? index : -1))
                if end == limit {
                    break
                }
                lower = end + 1
                if bytes[end] == 13, lower < limit, bytes[lower] == 10 {
                    lower += 1
                }
            }
            return lines
        }
    }

    /// Checks that replacing one occurrence in the rendered document accounts for its entire change.
    static func changes(_ before: String, to after: String, replacing original: String, with revised: String) -> Bool {
        guard original.isEmpty == false else { return false }
        var start = before.startIndex
        while let match = before.range(of: original, range: start..<before.endIndex) {
            if before.replacingCharacters(in: match, with: revised).utf8.elementsEqual(after.utf8) {
                return true
            }
            start = match.upperBound
        }
        return false
    }
}
