@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct EmptyInterpolatedStringRuleTests {
    @Test
    func checksEmptyStringsAndPreservesComments() throws {
        let config = try #require(makeConfig(nil, EmptyInterpolatedStringRule.identifier))
        let file = Example(code: ##"""
            func f() {
                let a = "a\("")b"
                let b = #"c\#("")d"#
                let c = "e\(/* reason */ "")f"
                let d = "\("value")"
                let e = #"x\\#("")#n"#
                print(a, b, c, d, e, "\("")")
            }
            """##)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3])
    }
}
