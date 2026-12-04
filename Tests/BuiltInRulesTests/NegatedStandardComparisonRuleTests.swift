@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct NegatedStandardComparisonRuleTests {
    @Test
    func resolvesTheProposedInverseInItsOriginalContext() throws {
        let config = try #require(makeConfig(nil, NegatedStandardComparisonRule.identifier))
        let file = Example(code: """
            final class Box {}
            func !== (lhs: Box, rhs: Box) -> Bool { true }
            func review(_ a: Box, _ b: Box, first: AnyObject, second: AnyObject, n: Int) {
                _ = !(a === b)
                _ = !(first === second)
                _ = !(n == 4)
                _ = !(n >= 4)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [5, 6])
    }
}
