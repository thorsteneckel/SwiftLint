@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct OrderIndependentSetIterationRuleTests {
    @Test
    func keepsDeduplicationAndObservableIterationOrder() throws {
        let config = try #require(makeConfig(nil, OrderIndependentSetIterationRule.identifier))
        let file = Example(code: """
            func f(_ input: Int) -> Int {
                var value = input
                for n in Set([1, 2]) { value |= n }
                for n in Set([0x10, 16]) { value ^= n }
                for n in Set([1, 2]) { value += n }
                for n in Set([1, 2]) { print(n); value &= n }
                for n in Set([1, input]) { value &*= n }
                return value
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3])
    }
}
