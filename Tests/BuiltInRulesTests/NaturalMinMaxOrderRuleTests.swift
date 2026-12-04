@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct NaturalMinMaxOrderRuleTests {
    @Test
    func resolvesTheProposedMinimumAndMaximumSeparately() throws {
        let config = try #require(makeConfig(nil, NaturalMinMaxOrderRule.identifier))
        let file = Example(code: """
            extension Array where Element == Int { func min() -> Int? { last } }
            func extrema(_ values: [Int], _ names: [String]) {
                _ = values.min(by: <)
                _ = values.max(by: <)
                _ = names.min { left, right in left < right }
                _ = names.max { $0.count < $1.count }
                _ = names.min { $1 < $0 }
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4, 5])
    }
}
