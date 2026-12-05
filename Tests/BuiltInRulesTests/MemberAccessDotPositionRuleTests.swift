import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct MemberAccessDotPositionRuleTests {
    @Test
    func memberNamesAndLineEndings() {
        let cases: [(String, Int)] = [
            ("let value = source .\r\nvalue", 1),
            ("let value = source .\rvalue", 1),
            ("let value = source /* before */ .\nvalue", 1),
            ("let value = source /* before\n */ .value", 0),
            ("let value = source .\nfirst .\nsecond()", 2),
            ("let value = source.\n", 0),
            ("let value = source? .\nmethod()", 1),
            ("let value = source! .\nmethod()", 1),
            ("let value = \"source.\\nvalue\"", 0),
        ]
        for (contents, expected) in cases {
            let rule = MemberAccessDotPositionRule()
            #expect(rule.validate(file: SwiftLintFile(contents: contents)).count == expected, "\(contents)")
        }
    }
}
