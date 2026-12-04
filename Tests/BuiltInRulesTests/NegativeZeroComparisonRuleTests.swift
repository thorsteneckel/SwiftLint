@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct NegativeZeroComparisonRuleTests {
    @Test
    func checksOnlyFloatingPointLiteralsAndOrdinaryComparisons() throws {
        let config = try #require(makeConfig(nil, NegativeZeroComparisonRule.identifier))
        let example = Example(code: """
            typealias Number = Double
            func inspect(_ x: Number) {
                _ = x == (-0.0)
                _ = -0.0e-12 >= x
                _ = x == -0x01p-12
                _ = x == -0
                _ = x.bitPattern == (-0.0 as Double).bitPattern
            }
            """)
        let findings = violations(example, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 4])
    }
}
