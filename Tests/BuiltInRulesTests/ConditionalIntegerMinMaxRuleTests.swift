@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ConditionalIntegerMinMaxRuleTests {
    @Test
    func checksTernariesAndReturningIfBranches() throws {
        let config = try #require(makeConfig(nil, ConditionalIntegerMinMaxRule.identifier))
        let file = Example(code: """
            func pick(_ a: Int, _ b: Int) -> Int {
                let lo = a <= b ? a : b
                let hi = if a < b { b } else { a }
                print(lo, hi)
                if a >= b { return b } else { return a }
            }
            func f(_ a: Double, _ b: Double) -> Double { a < b ? a : b }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3, 5])
    }
}
