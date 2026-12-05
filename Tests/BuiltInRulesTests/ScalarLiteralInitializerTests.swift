@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ScalarLiteralInitializerTests {
    @Test
    func keepsNumericWidthAndOverloadChoice() throws {
        let config = try #require(makeConfig(nil, RedundantScalarLiteralInitializerRule.identifier))
        let file = Example(code: """
            func pick(_ n: Int) {}
            func pick(_ n: UInt8) {}
            func test() {
                let a = Int(1)
                let b: UInt8 = UInt8(2)
                let c = UInt8(3)
                pick(UInt8(4))
                let d = Int(1.5)
                print(a, b, c, d)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4, 5])
    }
}
