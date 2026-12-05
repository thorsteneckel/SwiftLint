@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ExponentialNotationStyleRuleTests {
    @Test(arguments: ["1e6", "9.999e6", "00_1.25E+2", "3.14e0", "0e1", "0.0e-3", "-0.0e1"])
    func scientificAcceptsNormalizedAndZeroMantissas(literal: String) {
        let file = SwiftLintFile(contents: "let value = \(literal)")
        #expect(!file.syntaxTree.hasError)
        #expect(ExponentialNotationStyleRule().validate(file: file).isEmpty)
    }

    @Test(arguments: ["0.999e6", "10e6", "00010E-1", "0.3e4"])
    func scientificReportsMantissasOutsideItsRange(literal: String) {
        let file = SwiftLintFile(contents: "let value = \(literal)")
        #expect(!file.syntaxTree.hasError)
        #expect(ExponentialNotationStyleRule().validate(file: file).count == 1)
    }

    @Test(arguments: ["0.1e3", "999.999e-3", "32e6", "0001e+0", "0e1"])
    func engineeringAcceptsItsBoundsAndZero(literal: String) throws {
        let rule = try ExponentialNotationStyleRule(configuration: ["style": "engineering"])
        let file = SwiftLintFile(contents: "let value = \(literal)")
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test(arguments: ["0.0999e3", "1000e3", "3.2e7", "1e-4", "1e+4"])
    func engineeringReportsItsBoundsAndExponents(literal: String) throws {
        let rule = try ExponentialNotationStyleRule(configuration: ["style": "engineering"])
        let file = SwiftLintFile(contents: "let value = \(literal)")
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).count == 1)
    }

    @Test(arguments: ["1e5", "101e5", "00_12e0", "0.0e1"])
    func integralAcceptsIntegerAndZeroMantissas(literal: String) throws {
        let rule = try ExponentialNotationStyleRule(configuration: ["style": "integral"])
        let file = SwiftLintFile(contents: "let value = \(literal)")
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test(arguments: ["10e5", "1_20e4", "1.0e3", "3.2e7"])
    func integralReportsFractionalAndTrailingZeroMantissas(literal: String) throws {
        let rule = try ExponentialNotationStyleRule(configuration: ["style": "integral"])
        let file = SwiftLintFile(contents: "let value = \(literal)")
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).count == 1)
    }

    @Test
    func handlesSignedAndVeryLargeExponentsWithoutIntegerConversion() throws {
        let rule = try ExponentialNotationStyleRule(configuration: ["style": "engineering"])
        let source = """
        let a = -1e+999_999_999_999_999_999_999_999
        let b = 1E-999_999_999_999_999_999_999_999
        let c = 1e+999_999_999_999_999_999_999_998
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = rule.validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
    }

    @Test(arguments: ["Float", "Double", "Decimal", "CustomLiteral"])
    func checksLiteralSpellingWithoutResolvingItsContextualType(type: String) {
        let file = SwiftLintFile(contents: "let value: \(type) = 10e6")
        #expect(!file.syntaxTree.hasError)
        #expect(ExponentialNotationStyleRule().validate(file: file).count == 1)
    }

    @Test
    func checksTheMantissaAfterASeparateMinusToken() {
        let file = SwiftLintFile(contents: "let value = -10e6")
        #expect(!file.syntaxTree.hasError)
        let result = ExponentialNotationStyleRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.character == 14)
    }

    @Test(arguments: [
        "let value = 12.5",
        "let value = 0x1.Ap4",
        "let value = 0x1.Ep+4",
        "let value = 0x1.ep-4",
        "let text = \"10e6\"",
        "// 10e6\nlet value = 1",
        "let value = .5e2",
        "let value = 1.5E",
    ])
    func ignoresOtherLiteralsAndRecoveredSyntax(source: String) {
        #expect(ExponentialNotationStyleRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksEachConditionalCompilationBranch() {
        let source = """
        #if DEBUG
        let a = 10e6
        #else
        let b = 0.3e4
        #endif
        """
        let result = ExponentialNotationStyleRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 4])
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        let first = 10e6
        // swiftlint:disable exponential_notation_style
        let ignored = 10e6
        // swiftlint:enable exponential_notation_style
        let last = 0.3e4
        """
        let config = try #require(makeConfig(nil, ExponentialNotationStyleRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test
    func supportsSeverityAndRejectsUnknownStyles() throws {
        let file = SwiftLintFile(contents: "let value = 10e6")
        let errorRule = try ExponentialNotationStyleRule(configuration: ["severity": "error"])
        #expect(errorRule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: ExponentialNotationStyleRule.identifier)) {
            try ExponentialNotationStyleRule(configuration: ["style": "unknown"])
        }
    }

    @Test
    func reportsPositionAfterUnicodeAndCRLF() {
        let file = SwiftLintFile(contents: "// 😀\r\nlet value = 10e6")
        let result = ExponentialNotationStyleRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 13)
    }
}
