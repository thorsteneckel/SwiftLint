@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct BooleanConditionalOrRuleTests {
    @Test
    func keepsComputedAndMutableConditions() throws {
        let config = try #require(makeConfig(nil, BooleanConditionalOrRule.identifier))
        let file = Example(code: """
            func fallback() -> Bool { Bool.random() }
            func f(_ flag: Bool, other: Bool, mutable: inout Bool) {
                _ = flag ? flag : fallback()
                _ = flag ? flag : other
                _ = mutable ? mutable : false
                var computed: Bool { Bool.random() }
                _ = computed ? computed : other
                _ = flag ? other : false
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 4])
    }
}
