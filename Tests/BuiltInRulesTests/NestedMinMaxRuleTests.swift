@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct NestedMinMaxRuleTests {
    @Test
    func checksStableIntegerArgumentsAndOverlappingCalls() throws {
        let config = try #require(makeConfig(nil, NestedMinMaxRule.identifier))
        let file = Example(code: """
            func choose(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ get: () -> Int) {
                let low = min(a, min(b, min(c, d)))
                let high = max(max(a, b), max(c, d))
                let mixed = max(a, min(b, c))
                let sideEffect = min(a, min(get(), b))
                print(low, high, mixed, sideEffect)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3])
    }
}
