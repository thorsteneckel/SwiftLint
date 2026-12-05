@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct InterpolatedStringLiteralRuleTests {
    @Test
    func checksStaticTextWithoutChangingEscapes() throws {
        let config = try #require(makeConfig(nil, InterpolatedStringLiteralRule.identifier))
        let file = Example(code: ##"""
            func f() {
                let a = "a\("héllo")b"
                let b = #"c\#("字")d"#
                let c = "e\(/* reason */ "x")f"
                let d = "\("")"
                let e = #"x\#("\n")"#
                print(a, b, c, d, e, "\("value")")
            }
            """##)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3])
    }
}
