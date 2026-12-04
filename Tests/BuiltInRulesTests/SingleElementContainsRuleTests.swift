@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SingleElementContainsRuleTests {
    @Test
    func checksStandardValuesAndRetainsEvaluationOrder() throws {
        let config = try #require(makeConfig(nil, SingleElementContainsRule.identifier))
        let file = Example(code: """
            func first() -> Int { 1 }
            func second() -> Int { 2 }
            func matches(_ needle: Int, _ optional: Int?) {
                let a = [first()].contains(second())
                let b = [0].contains(needle)
                let c = [optional].contains(needle)
                let d = [0, 1].contains(needle)
                print(a, b, c, d)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4, 5])
    }
}
