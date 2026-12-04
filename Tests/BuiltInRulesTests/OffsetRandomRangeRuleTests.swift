@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct OffsetRandomRangeRuleTests {
    @Test
    func preservesBoundsAndExcludesExplicitGenerators() throws {
        let config = try #require(makeConfig(nil, OffsetRandomRangeRule.identifier))
        let file = Example(code: """
            func f(_ offset: Int, _ generator: inout SystemRandomNumberGenerator) {
                let halfOpen = Int.random(in: 0..<4) + 10
                let closed = Int.random(in: -3...5) - 2
                let variable = Int.random(in: 0...3) + offset
                let observed = Int.random(in: 0...3, using: &generator) + 4
                let overflow = Int.random(in: 0...2_147_483_647) + 1
                print(halfOpen, closed, variable, observed, overflow)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3])
        #expect(findings.map(\.reason).contains { $0.contains("10 ..< 14") })
        #expect(findings.map(\.reason).contains { $0.contains("-5 ... 3") })
    }
}
