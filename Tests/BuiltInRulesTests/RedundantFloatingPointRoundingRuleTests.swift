@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RedundantFloatingPointRoundingRuleTests {
    @Test
    func checksConstantsModesAndInferredTypes() throws {
        let config = try #require(makeConfig(nil, RedundantFloatingPointRoundingRule.identifier))
        let file = Example(code: """
            func f(_ dynamicMode: () -> FloatingPointRoundingRule, _ x: Double) {
                let minusZero: Float = -0.0
                let alias = minusZero
                let a = alias.rounded(.up)
                let b = (4.0).rounded(FloatingPointRoundingRule.down)
                let c = (3.125).rounded(.towardZero)
                let d = x.rounded()
                let e = alias.rounded(dynamicMode())
                let g = Double.infinity.rounded()
                print(a, b, c, d, e, g)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4, 5])
    }
}
