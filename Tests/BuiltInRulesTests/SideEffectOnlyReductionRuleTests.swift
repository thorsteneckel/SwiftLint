@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SideEffectOnlyReductionRuleTests {
    @Test
    func preservesThrowingActionsAndDiscardsOnlyUnusedResults() throws {
        let config = try #require(makeConfig(nil, SideEffectOnlyReductionRule.identifier))
        let file = Example(code: """
            func log(_ n: Int) throws {}
            func run(_ values: [Int], _ sink: (Int) -> Void) throws {
                _ = values.reduce(into: 0) { _, value in sink(value) }
                let _ = try values.reduce(into: 0) { unused, value in try log(value) }
                _ = values.reduce(into: 0) { total, value in total += value }
                let used = values.reduce(into: 0) { _, value in sink(value) }
                print(used)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 4])
    }
}
