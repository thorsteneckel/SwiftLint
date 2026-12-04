@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RedundantBooleanComparisonRuleTests {
    @Test
    func distinguishesBooleanAliasesAndOptionalValues() throws {
        let config = try #require(makeConfig(nil, RedundantBooleanComparisonRule.identifier))
        let example = Example(code: """
            typealias Flag = Bool
            func run(_ value: Flag, optional: Flag?) {
                _ = value == false
                _ = false != value
                _ = optional == false
                _ = true != optional
            }
            """)
        let findings = violations(example, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 4])
        #expect(findings.map(\.reason) == ["Test the negated Boolean value", "Use the Boolean value directly"])
    }

    @Test
    func respectsCustomOperators() throws {
        let config = try #require(makeConfig(nil, RedundantBooleanComparisonRule.identifier))
        let example = Example(code: """
            func == (left: Bool, right: Bool) -> Int { right ? 1 : 0 }
            func check(_ input: Bool) -> Int { input == false }
            """)
        #expect(violations(example, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
