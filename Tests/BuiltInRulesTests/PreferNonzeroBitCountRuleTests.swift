@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct PreferNonzeroBitCountRuleTests {
    @Test
    func resolvesTheOperandAndTheSelectedStringInitializer() throws {
        let config = try #require(makeConfig(nil, PreferNonzeroBitCountRule.identifier))
        let file = Example(code: """
            extension String {
                init(_ bits: UInt8, radix: Int) { self = "111" }
            }
            func check(_ bits: UInt8, unsigned: UInt64, signed: Int64) {
                _ = String(bits, radix: 2).filter { $0 == "1" }.count
                _ = String(unsigned, radix: 2).filter { digit in digit == "1" }.count
                _ = String(signed, radix: 2).count(where: { $0 == "1" })
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [6])
    }
}
