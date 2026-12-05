import Foundation
import SwiftSyntax

/// Whole words in a compound Swift name, including acronym-to-word and numeric transitions.
struct ProjectIdentifierComponents {
    private let terms: Set<Data>
    private let caseSensitive: Bool

    init(terms: Set<String>, caseSensitive: Bool) {
        self.caseSensitive = caseSensitive
        self.terms = Set(terms.lazy.filter { !$0.isEmpty }.map {
            Data((caseSensitive ? $0 : $0.lowercased()).utf8)
        })
    }

    func restrictedWord(in token: TokenSyntax) -> String? {
        guard case let .identifier(spelling) = token.tokenKind else { return nil }
        let chars = Array(spelling.trimmingCharacters(in: CharacterSet(charactersIn: "`")))
        var words = [String]()
        var start: Int?
        for (index, char) in chars.enumerated() {
            if !char.isLetter, !char.isNumber {
                if let start {
                    words.append(String(chars[start..<index]))
                }
                start = nil
            } else if let from = start {
                let previous = chars[index - 1]
                let acronymEnd = previous.isUppercase && char.isUppercase &&
                    index + 1 < chars.count && chars[index + 1].isLowercase
                if char.isNumber != previous.isNumber || (previous.isLowercase && char.isUppercase) || acronymEnd {
                    words.append(String(chars[from..<index]))
                    start = index
                }
            } else {
                start = index
            }
        }
        if let start {
            words.append(String(chars[start...]))
        }
        guard words.count > 1 else { return nil }
        return words.first { terms.contains(Data((caseSensitive ? $0 : $0.lowercased()).utf8)) }
    }
}
