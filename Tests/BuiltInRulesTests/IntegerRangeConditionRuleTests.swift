@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct IntegerRangeConditionRuleTests {
    @Test
    func preservesBoundOpennessAndOperandIdentity() throws {
        let config = try #require(makeConfig(nil, IntegerRangeConditionRule.identifier))
        let file = Example(code: """
            func f(_ n: Int8, other: Int8, mutable: inout Int8) {
                _ = n >= -12 && n < 3
                _ = 10 >= n && 0 <= n
                _ = n > 0 && n < 6
                _ = n >= 8 && n < 6
                _ = n >= 0 && other <= 3
                _ = mutable >= 4 && mutable <= 8
                _ = n >= other && n <= 10
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3])
    }
}
