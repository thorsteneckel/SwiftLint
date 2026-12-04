@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ConstantRadixIntegerRuleTests {
    @Test
    func preservesBoundsAndOptionalResults() throws {
        let config = try #require(makeConfig(nil, ConstantRadixIntegerRule.identifier))
        let file = Example(code: #"""
            typealias Tiny = Int8
            func f() {
                let a = Tiny("-80", radix: 16)
                let b = UInt8("11111111", radix: 2)
                let c = Int8("80", radix: 16)
                let d = UInt8("100", radix: 16)
                let e = Int("1_0", radix: 8)
                print(a as Any, b as Any, c as Any, d as Any, e as Any)
            }
            """#)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 4])
        #expect(findings.first?.reason.contains("Swift.Optional<Swift.Int8>.some(-0x80)") == true)
    }
}
