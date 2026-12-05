@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct InterpolatedFormatTemplateRuleTests {
    @Test
    func distinguishesFormatInputsFromOrdinaryValues() throws {
        let config = try #require(makeConfig(nil, InterpolatedFormatTemplateRule.identifier))
        let file = Example(code: #"""
            import Foundation
            func f(_ text: String, n: Int) {
                let value = text
                let base = "entry: \(value)"
                let format = base
                _ = String(format: format)
                NSLog("entry: \(text)")
                NSLog("entry: %@", text)
                _ = String(format: "entry: \(n)")
                let fixed = "ordinary"
                NSLog("entry: \(fixed)")
                print(base)
            }
            """#)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [6, 7])
    }
}
