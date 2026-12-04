@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SwitchForEqualityAlternativesRuleTests {
    @Test
    func distinguishesMembershipFromMutableRepeatedReads() throws {
        let config = try #require(makeConfig(nil, SwitchForEqualityAlternativesRule.identifier))
        let file = Example(code: """
            func f(_ x: Int, _ y: Int, _ s: String, _ change: inout Int) {
                if x == 1 || 2 == x || x == 3 { print(x) }
                if s == "a" || s == "b" || s == "c" { print(s) }
                if x == 1 || x == 2 { print(x) }
                if change == 1 || change == 2 || change == 3 { print(change) }
                if x == 1 || y == 2 || x == 3 { print(x) }
                if x == 1 || x == 2 || x == 0x2 { print(x) }
                for _ in 0...2 { if x == 1 || x == 2 || x == 3 { break } }
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3])
    }
}
