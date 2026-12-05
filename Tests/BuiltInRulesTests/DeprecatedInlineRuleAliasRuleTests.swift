@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DeprecatedInlineRuleAliasRuleTests {
    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "// swiftlint:disable:next if_let_shadowing")
        let defaultRule = DeprecatedInlineRuleAliasRule()
        let errorRule = try DeprecatedInlineRuleAliasRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: DeprecatedInlineRuleAliasRule.identifier)) {
            try DeprecatedInlineRuleAliasRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func checksOnlyParsedCommandsAndCurrentBuiltInAliases() {
        let source = """
        // swiftlint:disable:next if_let_shadowing
        // swiftlint:enable variable_name
        // swiftlint:disable shorthand_optional_binding
        // swiftlint:disable:next unknown_rule
        // swiftlint:invalid if_let_shadowing
        /* swiftlint:disable if_let_shadowing */
        /// swiftlint:disable if_let_shadowing
        let text = "swiftlint:disable if_let_shadowing"
        """
        let violations = DeprecatedInlineRuleAliasRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 2])
    }

    @Test
    func ignoresUnknownRuleIdentifiers() {
        let source = "// swiftlint:disable:next unknown_rule"
        let file = SwiftLintFile(contents: source)
        #expect(DeprecatedInlineRuleAliasRule().validate(file: file).isEmpty)
    }

    @Test
    func multipleAliasesAreReportedOncePerCommand() {
        let source = "// swiftlint:disable if_let_shadowing variable_name"
        let violations = DeprecatedInlineRuleAliasRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "let emoji = \"😀\" // swiftlint:disable:this if_let_shadowing"
        let violations = DeprecatedInlineRuleAliasRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 21)
    }

    @Test
    func linterSuppressesAliasAdvisoryWhenTheSameCommandDisablesAll() throws {
        let source = "// swiftlint:disable:this if_let_shadowing all"
        let direct = DeprecatedInlineRuleAliasRule().validate(file: SwiftLintFile(contents: source))
        #expect(direct.count == 1)

        let config = try #require(makeConfig(nil, DeprecatedInlineRuleAliasRule.identifier,
                                             skipDisableCommandTests: true))
        #expect(TestHelpers.violations(Example(code: source), config: config).isEmpty)
    }

    @Test(arguments: ["deprecated_inline_rule_alias", "all"])
    func linterRespectsDisableAndReenable(disabledIdentifier: String) throws {
        let source = """
        // swiftlint:disable \(disabledIdentifier)
        // swiftlint:disable:next if_let_shadowing
        // swiftlint:enable \(disabledIdentifier)
        // swiftlint:disable:next variable_name
        """
        let direct = DeprecatedInlineRuleAliasRule().validate(file: SwiftLintFile(contents: source))
        #expect(direct.map(\.location.line) == [2, 4])

        let config = try #require(makeConfig(nil, DeprecatedInlineRuleAliasRule.identifier,
                                             skipDisableCommandTests: true))
        let linted = TestHelpers.violations(Example(code: source), config: config)
        #expect(linted.map(\.location.line) == [4])
    }

    @Test
    func checksEachConditionalCompilationBranch() {
        let source = """
        #if FIRST
        // swiftlint:disable:next if_let_shadowing
        #else
        // swiftlint:enable variable_name
        #endif
        """
        let violations = DeprecatedInlineRuleAliasRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [2, 4])
    }
}
