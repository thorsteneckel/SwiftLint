@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SoleStringInterpolationRuleTests {
    @Test
    func checksAssignmentsAndOrdinaryStringValues() throws {
        let config = try #require(makeConfig(nil, SoleStringInterpolationRule.identifier))
        let file = Example(code: #"""
            func copy(_ input: String, result: inout String) {
                let a = "\(input)"
                let b: Swift.String = "\(input)"
                result = "\(input)"
                print(a, b, "\(input)", "=\(input)")
            }
            """#)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3, 4])
    }

    @Test
    func preservesCustomInterpolation() throws {
        let config = try #require(makeConfig(nil, SoleStringInterpolationRule.identifier))
        let file = Example(code: #"""
            extension DefaultStringInterpolation {
                mutating func appendInterpolation(_ text: String) { appendLiteral("custom") }
            }
            func copy(_ input: String) {
                let a = "\(input)"
                print(a)
            }
            """#)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
