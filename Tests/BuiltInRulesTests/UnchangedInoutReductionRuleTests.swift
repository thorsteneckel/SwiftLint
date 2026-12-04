@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UnchangedInoutReductionRuleTests {
    @Test
    func distinguishesDiscardedCalculationsFromUpdates() throws {
        let config = try #require(makeConfig(nil, UnchangedInoutReductionRule.identifier))
        let file = Example(code: """
            func f(_ input: [Int]) -> Int {
                let unused = input.reduce(into: 0) { _, _ in }
                let empty = input.reduce(into: 0) { _, _ in }
                let sum = input.reduce(into: 0) { result, n in _ = result + n }
                let good = input.reduce(into: 0) { result, n in result += n }
                return empty + sum + good
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 4])
    }
}
