@testable import SwiftLintBuiltInRules
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ConfusableDocCommentScalarRuleTests {
    @Test
    func respectsContextAndAllowedSpellings() throws {
        let options: [String: Any] = ["allowed_words": ["p\u{0430}ypal"], "check_punctuation": true]
        let config = try #require(makeConfig(options, ConfusableDocCommentScalarRule.identifier))
        let example = Example(code: """
            /// p\u{0430}ypal x\u{2212}y
            /** x\u{217F}y */
            // x\u{217F}y
            let text = "p\u{0430}ypal"
            """)
        let reasons = violations(example, config: config).map(\.reason)
        #expect(reasons == ["U+2212 resembles \"-\" (U+002D)", "U+217F resembles \"rn\" (U+0072 U+006E)"])
    }
}
