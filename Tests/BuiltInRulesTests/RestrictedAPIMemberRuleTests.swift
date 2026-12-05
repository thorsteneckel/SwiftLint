@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RestrictedAPIMemberRuleTests {
    @Test
    func distinguishesTheStandardStringFromAnApplicationProperty() throws {
        let config = try #require(makeConfig(
            ["members": ["Swift.String.count": "stored length"]], RestrictedAPIMemberRule.identifier
        ))
        let source = Example(code: """
            struct Local { let count: Int }
            func inspect(_ local: Local, _ text: String) {
                _ = local.count
                _ = text.count
                // swiftlint:disable:next restricted_api_member
                _ = text.count
            }
            """)
        let findings = violations(source, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4])
        #expect(findings.first?.reason == "For `Swift.String.count`, use `stored length`")
    }

    @Test
    func requiresAModuleTypeMemberPathAndAnAlternative() {
        let entries = [
            ["count": "size"],
            ["String.count": "size"],
            ["Swift..count": "size"],
            ["Swift.String.count": " "],
        ]
        for entry in entries {
            #expect(throws: Issue.invalidConfiguration(ruleID: RestrictedAPIMemberRule.identifier)) {
                try RestrictedAPIMemberRule(configuration: ["members": entry])
            }
        }
    }
}
