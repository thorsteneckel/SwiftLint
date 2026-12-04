@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct BinaryOptionalPredicateRuleTests {
    @Test
    func checksEveryUseOfTheTwoStatePredicate() throws {
        let config = try #require(makeConfig(nil, BinaryOptionalPredicateRule.identifier))
        let file = Example(code: """
            private func matches(_ value: Int) -> Bool? {
                if value > 0 { return true } else { return nil }
            }
            private func accepts(_ value: Int) -> Bool { matches(value) ?? false }
            private func denies(_ value: Int) -> Bool { !(matches(value) ?? false) }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == 1)
    }
}
