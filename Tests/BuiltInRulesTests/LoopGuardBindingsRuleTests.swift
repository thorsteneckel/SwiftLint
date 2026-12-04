@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct LoopGuardBindingsRuleTests {
    @Test
    func keepsBothUpdatesBoundToTheirIterationValues() throws {
        let config = try #require(makeConfig(nil, LoopGuardBindingsRule.identifier))
        let file = Example(code: """
            func sum(_ pairs: [(Int?, Int?)]) -> Int {
                var total = 0
                for (first, second) in pairs {
                    if let first, let second {
                        total += first
                        total += second
                    }
                }
                return total
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == 1)
    }
}
