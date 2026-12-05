@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UnchangedReduceAccumulatorRuleTests {
    @Test
    func distinguishesReturnedParametersAndEffects() throws {
        let config = try #require(makeConfig(nil, UnchangedReduceAccumulatorRule.identifier))
        let file = Example(code: """
            func f(_ input: [Int], initial: Int) -> Int {
                let identity = input.reduce(initial) { total, _ in total }
                let other = input.reduce(initial) { _, step in step }
                let sum = input.reduce(initial) { total, step in total + step }
                let unchanged = input.reduce([Int]()) { values, _ in values }
                print(unchanged)
                return input.reduce(identity + other + sum, { total, _ in return total })
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 5, 7])
    }
}
