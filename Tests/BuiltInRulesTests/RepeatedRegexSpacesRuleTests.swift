import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RepeatedRegexSpacesRuleTests {
    @Test
    func onlyReportsMeaningfulSpacesAtConfiguredThreshold() throws {
        let config = try #require(makeConfig(["minimum_spaces": 3], "repeated_regex_spaces"))
        let source = #"""
            let short = #/one  two/#
            let nested = #/one(?x:   two)   three/#
            let escaped = #/one\   two/#
            let string = try Regex("a\u{20}  b")
            let dynamic = try Regex("a   \(two)")
            let icu = try NSRegularExpression(pattern: #"a[   ]b"#)
            """#
        #expect(violations(Example(code: source), config: config).compactMap(\.location.line).sorted() == [2, 4])
    }
}
