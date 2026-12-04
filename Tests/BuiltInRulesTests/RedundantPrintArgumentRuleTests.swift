@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RedundantPrintArgumentRuleTests {
    @Test
    func checksSeparatorsAndExplicitOutputTargets() throws {
        let config = try #require(makeConfig(nil, RedundantPrintArgumentRule.identifier))
        let file = Example(code: #"""
            func log(_ separator: String) {
                var stream = ""
                print(1, separator: " / ")
                Swift.print("", terminator: "!")
                print(1, separator: ",", to: &stream)
                print("", to: &stream)
                print(1, 2, separator: "")
                print(1, separator: separator)
            }
            """#)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 4, 5])
    }
}
