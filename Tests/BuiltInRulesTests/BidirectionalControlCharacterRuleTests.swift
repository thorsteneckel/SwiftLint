import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct BidirectionalControlCharacterRuleTests {
    @Test
    func reportsEveryDirectionalControlByCodePoint() {
        let controls = [0x061C, 0x200E, 0x200F] + Array(0x202A...0x202E) + Array(0x2066...0x2069)
        let text = String(String.UnicodeScalarView(controls.compactMap(Unicode.Scalar.init)))
        let findings = BidirectionalControlCharacterRule().validate(file: SwiftLintFile(contents: text))
        #expect(findings.compactMap(\.location.character) == Array(1...controls.count))
        #expect(findings.map(\.reason) == controls.map { codePoint in
            "Source contains the bidirectional control character " + String(format: "U+%04X", codePoint)
        })
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func preservesPhysicalLinesAndUTF16Columns(_ newline: String) {
        let source = "// עברית" + newline + "// 😀\u{2067}a\u{2069}"
        let findings = BidirectionalControlCharacterRule().validate(file: SwiftLintFile(contents: source))
        #expect(findings.compactMap(\.location.line) == [2, 2])
        #expect(findings.compactMap(\.location.character) == [6, 8])
    }

    @Test(arguments: ["\u{B}", "\u{C}", "\u{85}", "\u{2028}", "\u{2029}"])
    func keepsOtherUnicodeSeparatorsOnTheSameSourceLine(_ separator: String) {
        let source = "// 😀" + separator + "e\u{301}\u{200E}\n// \u{200F}"
        let findings = BidirectionalControlCharacterRule().validate(file: SwiftLintFile(contents: source))
        #expect(findings.compactMap(\.location.line) == [1, 2])
        #expect(findings.compactMap(\.location.character) == [9, 4])
    }

    @Test
    func supportsNamedExceptionsForLiteralFixtures() throws {
        let config = try #require(makeConfig(nil, BidirectionalControlCharacterRule.identifier))
        let source = "// swiftlint:disable:next bidirectional_control_character\n// \u{202E}\n// \u{202E}"
        let findings = violations(Example(code: source), config: config)
        #expect(findings.compactMap(\.location.line) == [3])
    }
}
