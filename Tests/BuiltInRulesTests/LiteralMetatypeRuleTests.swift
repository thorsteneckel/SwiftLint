@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct LiteralMetatypeRuleTests {
    @Test
    func checksUnconstrainedPureLiterals() throws {
        let config = try #require(makeConfig(nil, LiteralMetatypeRule.identifier))
        let file = Example(code: #"""
            func inspect(_ value: Int) {
                let t = Swift.type(of: 1)
                let nested = type(of: [[true], [false]])
                let unique = type(of: ["a": 1, "b": 2])
                let duplicate = type(of: ["a": 1, "a": 2])
                let evaluated = type(of: "\(value)")
                let explicit: Any.Type = type(of: 3)
                print(t, nested, unique, duplicate, evaluated, explicit)
            }
            """#)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3, 4])
    }
}
