@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ReadUnusedPrefixedVariableRuleTests {
    @Test
    func resolvesShadowingAndConfiguredPrefixes() throws {
        let settings = ["unused_prefixes": ["unused"]]
        let config = try #require(makeConfig(settings, ReadUnusedPrefixedVariableRule.identifier))
        let file = Example(code: """
            func f(_ unusedParameter: Int, _ change: (inout Int) -> Void) {
                let unusedOuter = 1
                do { let unusedOuter = 2; print(unusedOuter, unusedOuter) }
                var unusedWrite = 0
                unusedWrite = 1
                change(&unusedWrite)
                let _ordinary = 3
                print(_ordinary, unusedParameter)
                _ = unusedOuter
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3])
    }
}
