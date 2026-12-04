@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RedundantSplitDefaultsRuleTests {
    @Test
    func keepsArgumentsThatSelectTheStandardOverload() throws {
        let config = try #require(makeConfig(nil, RedundantSplitDefaultsRule.identifier))
        let file = Example(code: """
            extension Array where Element == Int {
                func split(separator: Int) -> [ArraySlice<Int>] { [] }
            }
            let original = [1, 0].split(separator: 0, maxSplits: Int.max, omittingEmptySubsequences: true)
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
