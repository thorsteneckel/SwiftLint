import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RegexControlCharacterRuleTests {
    @Test
    func interpretsEscapesInTheSelectedRegexDialect() throws {
        let config = try #require(makeConfig(nil, "regex_control_character"))
        let source = ##"""
            let swiftScalar = try Regex(#"\u{41 07}"#)
            let swiftOctal = #/[\o{11}]/#
            let swiftNamed = #/\t/#
            let icuLiteralO = try NSRegularExpression(pattern: #"\o{11}"#)
            let icuHex = try NSRegularExpression(pattern: #"\x{09}"#)
            let literalBackslash = try Regex(#"\\u0007"#)
            let decodedSwiftControl = try Regex("\u{01}")
            let dynamic = try Regex("a\(value)")
            """##
        #expect(violations(Example(code: source), config: config).compactMap(\.location.line).sorted() == [1, 2, 5, 7])
    }
}
