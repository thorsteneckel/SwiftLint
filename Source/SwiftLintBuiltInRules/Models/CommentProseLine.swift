import SwiftSyntax

/// A slice of original comment trivia and the byte position of its first content character.
struct CommentProseLine {
    let text: Substring
    let position: AbsolutePosition

    init(_ raw: Substring, start: AbsolutePosition) {
        text = raw.first == " " ? raw.dropFirst() : raw
        position = start.advanced(by: raw.base[..<text.startIndex].utf8.count)
    }

    var content: String {
        guard let last = text.lastIndex(where: { !$0.isWhitespace }) else { return "" }
        return String(text[...last])
    }

    static func block(_ comment: String, prefixLength: Int, start: AbsolutePosition) -> [Self] {
        let body = comment.dropFirst(prefixLength).dropLast(2)
        return body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { raw in
            let stripped = raw.drop(while: { $0 == " " || $0 == "\t" })
            return Self(stripped.first == "*" ? stripped.dropFirst() : raw, start: start)
        }
    }
}
