@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct GuardedStringAffixRemovalRuleTests {
    @Test
    func keepsGuardsAndMatchesOnlyTheSameAffixAndReceiver() throws {
        let config = try #require(makeConfig(nil, GuardedStringAffixRemovalRule.identifier))
        let file = Example(code: """
            func prefix(_ text: String, _ key: String) -> String {
                if text.hasPrefix(key) { return String(text[text.index(text.startIndex, offsetBy: key.count)...]) }
                return text
            }
            func suffix(_ text: String, _ key: String) -> Substring {
                if !key.isEmpty, text.hasSuffix(key) { return text[..<text.index(text.endIndex, offsetBy: -key.count)] }
                if text.hasSuffix(key) { return text[..<text.index(text.endIndex, offsetBy: -key.count)] }
                if text.hasSuffix("") { return text[..<text.index(text.endIndex, offsetBy: -"".count)] }
                if text.hasPrefix("id:") { return key[key.index(key.startIndex, offsetBy: "id:".count)...] }
                if text.hasPrefix("id:") { return text[text.index(text.startIndex, offsetBy: "ID:".count)...] }
                return text[...]
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 6])
        #expect(findings.first?.reason.contains("text.dropFirst(key.count)") == true)
        #expect(findings.last?.reason.contains("text.dropLast(key.count)") == true)
    }

    @Test
    func retainsSpecializedOverloadsAndMutableInputs() throws {
        let config = try #require(makeConfig(nil, GuardedStringAffixRemovalRule.identifier))
        let file = Example(code: """
            extension String { func dropFirst(_ count: Int) -> Substring { self[...] } }
            func prefix(_ text: String) -> Substring {
                if text.hasPrefix("é") { return text[text.index(text.startIndex, offsetBy: "é".count)...] }
                return text[...]
            }
            func suffix(_ source: String) -> Substring {
                var text = source
                if text.hasSuffix("é") { return text[..<text.index(text.endIndex, offsetBy: -"é".count)] }
                return text[...]
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func characterOffsetsPreserveTheOriginalBytes() {
        let strings = ["", "id:payload", "ék", "e\u{301}k", "k🇫🇷", "👩‍🔬data", "x", "é"]
        let affixes = ["", "id:", "é", "e\u{301}", "🇫🇷", "👩‍🔬", "missing"]
        for text in strings {
            for affix in affixes {
                let hasPrefix = text.hasPrefix(affix)
                let prefixSlice = hasPrefix ? text[text.index(text.startIndex, offsetBy: affix.count)...] : text[...]
                let prefixDrop = hasPrefix ? text.dropFirst(affix.count) : text[...]
                #expect(prefixSlice.utf8.elementsEqual(prefixDrop.utf8))

                let hasSuffix = text.hasSuffix(affix)
                let suffixSlice = hasSuffix ? text[..<text.index(text.endIndex, offsetBy: -affix.count)] : text[...]
                let suffixDrop = hasSuffix ? text.dropLast(affix.count) : text[...]
                #expect(suffixSlice.utf8.elementsEqual(suffixDrop.utf8))
            }
        }
    }
}
