import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct RestrictedImportsRuleTests {
    @Test
    func reportsConfiguredWarningSeverity() throws {
        try checkSeverity("warning", expected: .warning)
    }

    @Test
    func reportsConfiguredErrorSeverity() throws {
        try checkSeverity("error", expected: .error)
    }

    private func checkSeverity(_ severity: String, expected: ViolationSeverity) throws {
        let rule = try RestrictedImportsRule(configuration: [
            "restricted_modules": ["Forbidden"],
            "severity": severity,
        ])
        let violations = rule.validate(file: SwiftLintFile(contents: "import Forbidden"))
        #expect(violations.count == 1)
        #expect(violations.first?.severity == expected)
    }
}
