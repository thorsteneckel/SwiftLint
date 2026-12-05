@testable import SwiftLintBuiltInRules
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ConfusableStringScalarRuleTests {
    @Test
    func reportsTheCounterpartAndPreservesIntentionalSpellings() throws {
        let options: [String: Any] = [
            "allowed_words": ["p\u{0430}ypal"],
            "allowed_scalars": ["U+1D41A"],
            "check_punctuation": true,
        ]
        let config = try #require(makeConfig(options, ConfusableStringScalarRule.identifier))
        let example = Example(code: """
            let text = "p\u{0430}ypal p\u{1D41A}ypal x\u{2212}y x\u{217F}y"
            // p\u{0430}ypal
            let language = "Καλημέρα"
            """)
        let reasons = violations(example, config: config).map(\.reason)
        #expect(reasons == ["U+2212 resembles \"-\" (U+002D)", "U+217F resembles \"rn\" (U+0072 U+006E)"])
    }
}
