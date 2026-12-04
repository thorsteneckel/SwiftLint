@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DescribingInterpolationRuleTests {
    @Test
    func checksStandardRepresentationsPerInterpolation() throws {
        let config = try #require(makeConfig(nil, DescribingInterpolationRule.identifier))
        let file = Example(code: #"""
            func summary(_ text: String, _ count: Int) -> String {
                let line = "\(String(describing: text)): \(String(describing: count))"
                let debug = "\(String(reflecting: text))"
                return line + debug
            }
            """#)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 2])
    }
}
