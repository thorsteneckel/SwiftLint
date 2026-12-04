@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RangePatternContainsRuleTests {
    @Test
    func distinguishesMembershipFromPatternsAndOverloads() throws {
        let config = try #require(makeConfig(nil, RangePatternContainsRule.identifier))
        let file = Example(code: """
            func ~= (lhs: Range<Int>, rhs: Int) -> Bool { false }
            extension PartialRangeFrom where Bound == Int {
                func contains(_ other: Int) -> Bool { false }
            }
            func f(_ range: Range<Int>, closed: ClosedRange<Int>, partial: PartialRangeFrom<Int>, n: Int) {
                _ = range ~= n
                _ = closed ~= n
                _ = partial ~= n
                _ = (1...3) ~= 2
                switch n { case 1...3: break; default: break }
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [7, 9])
    }
}
