@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct NeutralIntegerOperationRuleTests {
    @Test
    func resolvesTheOperandTypeAndPreservesEvaluation() throws {
        let config = try #require(makeConfig(nil, NeutralIntegerOperationRule.identifier))
        let example = Example(code: """
            typealias Bits = UInt64
            func inspect(_ get: () -> Bits) {
                _ = get() + 0x00
                _ = 0b0_1 &* get()
                _ = get() / 0o01
                _ = 1 / get()
                _ = get() - 0x0e2
                _ = 0 &- get()
            }
            func inspect<T: BinaryInteger>(_ n: T) -> T { n + 0 }
            func inspect(_ n: Double) -> Double { n * 1 }
            """)
        let findings = violations(example, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 4, 5])
    }

    @Test
    func respectsCustomOperatorsOnStandardOperands() throws {
        let config = try #require(makeConfig(nil, NeutralIntegerOperationRule.identifier))
        let example = Example(code: """
            func + (left: Int, right: Int) -> String { "custom" }
            func render(_ n: Int) -> String { n + 0 }
            """)
        #expect(violations(example, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
