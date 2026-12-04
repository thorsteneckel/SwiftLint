import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct InvalidRegexPatternRuleTests {
    @Test
    func usesTheNamedEngineAndStaticOptions() throws {
        let config = try #require(makeConfig(nil, "invalid_regex_pattern"))
        let source = ##"""
            let swiftScalar = try Regex(#"\u{41}"#)
            let icuUnsupported = try NSRegularExpression(pattern: #"\u{41}"#)
            let verbatim = try Foundation.NSRegularExpression(pattern: "[", options: [.ignoreMetacharacters])
            let invalid = try Foundation.NSRegularExpression(pattern: "[", options: [.caseInsensitive])
            let unknown = try NSRegularExpression(pattern: "[", options: [flags])
            let native = #/[a-z]+/#
            let literal = try Regex(verbatim: "[")
            """##
        #expect(violations(Example(code: source), config: config).compactMap(\.location.line).sorted() == [2, 4])
    }
}
