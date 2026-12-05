@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DecimalExponentCaseRuleTests {
    @Test
    func defaultsConfigurationAndSeverity() throws {
        let file = SwiftLintFile(contents: "let n = 1.5E2")
        let defaultRule = DecimalExponentCaseRule()
        let uppercaseRule = try DecimalExponentCaseRule(configuration: ["exponent_case": "uppercase"])
        let errorRule = try DecimalExponentCaseRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(uppercaseRule.validate(file: file).isEmpty)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func uppercasePreferenceReportsLowercaseExponent() throws {
        let rule = try DecimalExponentCaseRule(configuration: ["exponent_case": "uppercase"])
        let violations = rule.validate(file: SwiftLintFile(contents: "let n = 1.5e2"))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 12)
    }

    @Test
    func invalidConfigurationIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: DecimalExponentCaseRule.identifier)) {
            try DecimalExponentCaseRule(configuration: ["exponent_case": "mixed"])
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: DecimalExponentCaseRule.identifier)) {
            try DecimalExponentCaseRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func checksDecimalExponentForms() {
        let source = """
        let first = 1.5E2
        let alreadyLowercase = 1.5e2
        let signedExponent = 1.5E+2
        let hex = 0x1.Ep2
        let separator = 1_0.5E2
        let integerMantissa = 1E2
        let second = 2.5E3
        let text = "1.5E2"
        // 1.5E2
        """
        let violations = DecimalExponentCaseRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 3, 5, 6, 7])
    }

    @Test
    func decimalExponentSeparatorsAndSignsAreChecked() {
        let source = """
        let positive = 1.5E+2
        let negative = 1.5E-2
        let separator = 1_0.5E2_0
        let integerMantissa = 1E2
        let trailingSeparators = 1_.5_E+2_
        let hex = 0x1.Ep2
        let plain = 12.5
        """
        let violations = DecimalExponentCaseRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 2, 3, 4, 5])
    }

    @Test(arguments: ["let n = .5E2", "let n = . 5E2", "let n = .\n5E2"])
    func ignoresRecoveredLeadingDot(source: String) {
        #expect(DecimalExponentCaseRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: ["let n = 1...5E2", "let n = ...5E2"])
    func reportsValidRangeOperands(source: String) {
        let violations = DecimalExponentCaseRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
    }

    @Test
    func unrelatedSyntaxErrorDoesNotSuppressAnEarlierValidLiteral() {
        let source = "let good = 1E2\nlet broken ="
        let violations = DecimalExponentCaseRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        let first = 1E2
        // swiftlint:disable decimal_exponent_case
        let ignored = 1.5E+2
        // swiftlint:enable decimal_exponent_case
        let enabledAgain = 1_0E-2
        """
        let configuration = try #require(makeConfig(nil, DecimalExponentCaseRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "let emoji = \"😀\"; let n = 1.5E2"
        let violations = DecimalExponentCaseRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 30)
    }

    @Test
    func reportsColumnAfterCRLF() {
        let source = "let first = 0\r\nlet n = 1E2"
        let violations = DecimalExponentCaseRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 2)
        #expect(violations.first?.location.character == 10)
    }

    @Test
    func checksEachConditionalCompilationBranch() {
        let source = """
        #if FIRST
        let first = 1.5E2
        #else
        let second = 2.5E3
        #endif
        """
        let violations = DecimalExponentCaseRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [2, 4])
    }
}
