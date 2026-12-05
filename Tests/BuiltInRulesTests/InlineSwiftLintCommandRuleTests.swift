@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct InlineSwiftLintCommandRuleTests {
    @Test
    func severityAndAllowlistAreRespected() throws {
        let file = SwiftLintFile(contents: "// swiftlint:disable unused_import")
        let defaultRule = InlineSwiftLintCommandRule()
        let allowedRule = try InlineSwiftLintCommandRule(configuration: ["allowed_rules": ["unused_import"]])
        let errorRule = try InlineSwiftLintCommandRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(allowedRule.validate(file: file).isEmpty)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidConfigurationIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: InlineSwiftLintCommandRule.identifier)) {
            try InlineSwiftLintCommandRule(configuration: ["allowed_rules": true])
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: InlineSwiftLintCommandRule.identifier)) {
            try InlineSwiftLintCommandRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func mixedCommandIsReportedOnceAndAllRequiresExplicitAllowance() throws {
        let rule = try InlineSwiftLintCommandRule(configuration: ["allowed_rules": ["unused_import"]])
        let mixed = SwiftLintFile(contents: "// swiftlint:disable unused_import force_try")
        let all = SwiftLintFile(contents: "// swiftlint:disable all")
        let allowedAll = try InlineSwiftLintCommandRule(configuration: ["allowed_rules": ["all"]])
        #expect(rule.validate(file: mixed).count == 1)
        #expect(rule.validate(file: all).count == 1)
        #expect(allowedAll.validate(file: all).isEmpty)
    }

    @Test
    func documentedCommandsUseOnlyTheirRuleIdentifiersForTheAllowlist() throws {
        let rule = try InlineSwiftLintCommandRule(configuration: ["allowed_rules": ["unused_import"]])
        let allowed = SwiftLintFile(contents: "// swiftlint:disable unused_import - Intentional exception")
        let mixed = SwiftLintFile(contents: "// swiftlint:disable unused_import force_try - Intentional exception")
        #expect(rule.validate(file: allowed).isEmpty)
        #expect(rule.validate(file: mixed).count == 1)
    }

    @Test
    func linterSuppressesCommandAdvisoryWhenTheSameCommandDisablesAll() throws {
        let source = "// swiftlint:disable:this unused_import all"
        let direct = InlineSwiftLintCommandRule().validate(file: SwiftLintFile(contents: source))
        #expect(direct.count == 1)

        let config = try #require(makeConfig(nil, InlineSwiftLintCommandRule.identifier,
                                             skipDisableCommandTests: true))
        #expect(TestHelpers.violations(Example(code: source), config: config).isEmpty)
    }

    @Test(arguments: ["inline_swiftlint_command", "all"])
    func linterRespectsDisableAndReenable(disabledIdentifier: String) throws {
        let source = """
        // swiftlint:disable \(disabledIdentifier)
        // swiftlint:disable:next unused_import
        // swiftlint:enable \(disabledIdentifier)
        // swiftlint:disable:next force_try
        """
        let direct = InlineSwiftLintCommandRule().validate(file: SwiftLintFile(contents: source))
        #expect(direct.map(\.location.line) == [1, 2, 3, 4])

        let config = try #require(makeConfig(nil, InlineSwiftLintCommandRule.identifier,
                                             skipDisableCommandTests: true))
        let linted = TestHelpers.violations(Example(code: source), config: config)
        #expect(linted.count == 2)
        #expect(linted.compactMap(\.location.line).sorted() == [1, 4])
    }

    @Test
    func checksParsedCommandsAndIgnoresOtherText() {
        let source = """
        let text = "swiftlint:disable unused_import"
        /* swiftlint:disable unused_import */
        /// swiftlint:disable unused_import
        // swiftlint:invalid unused_import
        // swiftlint:disable:next unused_import
        // swiftlint:enable force_try
        """
        let violations = InlineSwiftLintCommandRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [5, 6])
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "let emoji = \"😀\" // swiftlint:disable:this unused_import"
        let violations = InlineSwiftLintCommandRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 21)
    }

    @Test
    func checksEachConditionalCompilationBranch() {
        let source = """
        #if FIRST
        // swiftlint:disable:next unused_import
        #else
        // swiftlint:enable force_try
        #endif
        """
        let violations = InlineSwiftLintCommandRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [2, 4])
    }
}
