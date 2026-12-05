import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct PairedCharacterSetTrimRuleTests {
    @Test
    func respectsTheOriginalSetAndDirection() throws {
        let config = try #require(makeConfig(nil, PairedCharacterSetTrimRule.identifier))
        let file = Example(code: PairedCharacterSetTrimRule.exampleHelpers + """
            func clean(_ text: String, _ other: CharacterSet) {
                let ascii = CharacterSet(charactersIn: " ")
                _ = leading(trailing(text, ascii), ascii)
                _ = trailing(leading(text, .whitespacesAndNewlines), CharacterSet.whitespacesAndNewlines)
                _ = leading(trailing(text, .newlines), .whitespaces)
                _ = leading(leading(text, .whitespaces), .whitespaces)
                _ = leading(trailing(text, ascii), other)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.count == 2)
        #expect(findings.first?.reason.contains("text.trimmingCharacters(in: ascii)") == true)
        #expect(findings.last?.reason.contains("text.trimmingCharacters(in: .whitespacesAndNewlines)") == true)
    }

    @Test
    func retainsSpecializedOverloads() throws {
        let config = try #require(makeConfig(nil, PairedCharacterSetTrimRule.identifier))
        let file = Example(code: PairedCharacterSetTrimRule.exampleHelpers + """
            extension String { func trimmingCharacters(in set: CharacterSet) -> String { self } }
            func clean(_ text: String) -> String { leading(trailing(text, .whitespaces), .whitespaces) }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func preservesScalarBytesAndNewlinePolicy() {
        let strings = ["", " ", "\r\n data\n", " \u{301}x", "é", "e\u{301}", "😀", "😀️", "👩‍🔬", "🇫🇷"]
        let sets: [CharacterSet] = [
            .whitespaces,
            .whitespacesAndNewlines,
            .newlines,
            CharacterSet(charactersIn: " "),
            CharacterSet(charactersIn: "😀"),
        ]
        for text in strings {
            for set in sets {
                let leading = text.unicodeScalars.drop(while: set.contains)
                let both = String.UnicodeScalarView(leading.reversed().drop(while: set.contains).reversed())
                #expect(String(both).utf8.elementsEqual(text.trimmingCharacters(in: set).utf8))
            }
        }
        #expect(" \nx\n ".trimmingCharacters(in: CharacterSet(charactersIn: " ")) == "\nx\n")
    }
}
