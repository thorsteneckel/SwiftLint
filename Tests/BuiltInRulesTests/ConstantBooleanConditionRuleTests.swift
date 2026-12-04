@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ConstantBooleanConditionRuleTests {
    @Test
    func severityConfigurationIsRespected() throws {
        let file = SwiftLintFile(contents: "if true {}")
        let defaultRule = ConstantBooleanConditionRule()
        let warningRule = try ConstantBooleanConditionRule(configuration: ["severity": "warning"])
        let errorRule = try ConstantBooleanConditionRule(configuration: ["severity": "error"])

        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(warningRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: ConstantBooleanConditionRule.identifier)) {
            try ConstantBooleanConditionRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func reportsEachCommaSeparatedConditionAtItsUngroupedPosition() {
        let file = SwiftLintFile(contents: "if ( /* c */ true), false {}")
        let violations = ConstantBooleanConditionRule().validate(file: file).sorted { $0.location < $1.location }

        #expect(violations.count == 2)
        #expect(violations.map(\.location.line) == [1, 1])
        #expect(violations.map(\.location.character) == [14, 21])
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let file = SwiftLintFile(contents: "let emoji = \"😀\"; if true {}")
        let violations = ConstantBooleanConditionRule().validate(file: file)

        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 22)
    }

    @Test
    func checksEachSyntacticConditionalCompilationBranch() {
        let contents = """
        #if FIRST
        if true {}
        #else
        if false {}
        #endif
        """
        let violations = ConstantBooleanConditionRule().validate(file: SwiftLintFile(contents: contents))
            .sorted { $0.location < $1.location }

        #expect(violations.count == 2)
        #expect(violations.map(\.location.line) == [2, 4])
        #expect(violations.map(\.location.character) == [4, 4])
    }

    @Test
    func whileFalseCheckIsDisabledByDefaultAndSupportsSeverity() throws {
        let file = SwiftLintFile(contents: "while false {}")
        #expect(ConstantBooleanConditionRule().validate(file: file).isEmpty)
        let rule = try ConstantBooleanConditionRule(configuration: ["severity": "error", "checks_while_false": true])
        let result = rule.validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.severity == .error)
        #expect(result.first?.location.character == 7)
        let shorthand = try ConstantBooleanConditionRule(configuration: "error")
        #expect(shorthand.validate(file: SwiftLintFile(contents: "if false {}")).first?.severity == .error)
    }

    @Test(arguments: ["while false {}", "while (false) {}", "while ((false)) {}"])
    func reportsOnlyExplicitFalseWithOptionalGrouping(source: String) throws {
        let rule = try ConstantBooleanConditionRule(configuration: ["checks_while_false": true])
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 1)
    }

    @Test(arguments: [
        "while true { break }",
        "while (true) { break }",
        "while enabled, false {}",
        "while let value = next(), false {}",
        "while false ? false : true {}",
        "while !true {}",
        "while #flag(false) {}",
        "repeat {} while false",
        "while false { broken(",
    ])
    func skipsUnsupportedLoopConditions(source: String) throws {
        let rule = try ConstantBooleanConditionRule(configuration: ["checks_while_false": true])
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func whileFalseRespectsDirectivesAndConditionalBranches() throws {
        let source = """
        #if FIRST
        while false {}
        // swiftlint:disable:next constant_boolean_condition
        while false {}
        #else
        while false {}
        #endif
        """
        let config = try #require(makeConfig(["checks_while_false": true], ConstantBooleanConditionRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 6])
    }

    @Test
    func whileFalseDisableNextSuppressesAFindingAndIsNotSuperfluous() throws {
        let source = "// swiftlint:disable:next constant_boolean_condition\nwhile false {}"
        let file = SwiftLintFile(contents: source)
        let rule = try ConstantBooleanConditionRule(configuration: ["checks_while_false": true])
        #expect(rule.validate(file: file).count == 1)
        let config = try #require(makeConfig(["checks_while_false": true], ConstantBooleanConditionRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func whileTrueDisableNextIsSuperfluous() throws {
        let source = "// swiftlint:disable:next constant_boolean_condition\nwhile true { break }"
        let file = SwiftLintFile(contents: source)
        let rule = try ConstantBooleanConditionRule(configuration: ["checks_while_false": true])
        #expect(rule.validate(file: file).isEmpty)
        let config = try #require(makeConfig(["checks_while_false": true], ConstantBooleanConditionRule.identifier))
        let result = violations(Example(code: source), config: config)
        #expect(result.map(\.ruleIdentifier) == ["superfluous_disable_command"])
    }

    @Test
    func whileFalseReportsUTF16Column() throws {
        let prefix = "let text = \"😀\"; while "
        let rule = try ConstantBooleanConditionRule(configuration: ["checks_while_false": true])
        let result = rule.validate(file: SwiftLintFile(contents: prefix + "false {}"))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 1)
        #expect(result.first?.location.character == prefix.utf16.count + 1)
    }

    @Test
    func preservesRejectedSeverityOnlyConfigurations() {
        #expect(throws: Issue.nothingApplied(ruleID: ConstantBooleanConditionRule.identifier)) {
            try ConstantBooleanConditionRule(configuration: 42)
        }
        #expect(throws: Issue.nothingApplied(ruleID: ConstantBooleanConditionRule.identifier)) {
            try ConstantBooleanConditionRule(configuration: ["severity": 42])
        }
    }

    @Test
    func configurationUpdatesAreAtomicAndRepeatable() throws {
        var config = ConstantBooleanConditionConfiguration()
        try config.apply(configuration: ["severity": "error", "checks_while_false": true])
        #expect(config.severity == .error)
        #expect(config.checksWhileFalse)

        #expect(throws: Issue.invalidConfiguration(ruleID: ConstantBooleanConditionRule.identifier)) {
            try config.apply(configuration: ["severity": "warning", "checks_while_false": "yes"])
        }
        #expect(config.severity == .error)
        #expect(config.checksWhileFalse)

        #expect(throws: Issue.invalidConfiguration(ruleID: ConstantBooleanConditionRule.identifier)) {
            try config.apply(configuration: ["severity": "invalid", "checks_while_false": false])
        }
        #expect(config.severity == .error)
        #expect(config.checksWhileFalse)

        try config.apply(configuration: "warning")
        #expect(config.severity == .warning)
        #expect(config.checksWhileFalse)
        try config.apply(configuration: ["checks_while_false": false])
        #expect(config.severity == .warning)
        #expect(!config.checksWhileFalse)
    }

    @Test
    func rejectsInvalidWhileFalseConfiguration() {
        #expect(throws: Issue.invalidConfiguration(ruleID: ConstantBooleanConditionRule.identifier)) {
            try ConstantBooleanConditionRule(configuration: ["checks_while_false": "yes"])
        }
    }

    @Test(arguments: [
        "if true ? false : {}",
        "if true { broken(",
        "guard false else {",
    ])
    func constructsWithSyntaxErrorsAreSkipped(contents: String) {
        let violations = ConstantBooleanConditionRule().validate(file: SwiftLintFile(contents: contents))
        #expect(violations.isEmpty)
    }
}
