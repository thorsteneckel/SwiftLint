@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UnneededExtendedStringDelimiterRuleTests {
    @Test
    func severityConfigurationIsRespected() throws {
        let file = SwiftLintFile(contents: "let text = #\"hello\"#")
        let defaultRule = UnneededExtendedStringDelimiterRule()
        let warningRule = try UnneededExtendedStringDelimiterRule(configuration: ["severity": "warning"])
        let errorRule = try UnneededExtendedStringDelimiterRule(configuration: ["severity": "error"])

        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(warningRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: UnneededExtendedStringDelimiterRule.identifier)) {
            try UnneededExtendedStringDelimiterRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func reportsOpeningDelimiterAtUTF16Column() {
        let source = "let emoji = \"😀\"; let text = ##\"Grüße 😀\"##"
        let violations = UnneededExtendedStringDelimiterRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 30)
    }

    @Test
    func ignoresRawLiteralSpellingInsideAnOrdinaryString() {
        let source = ##"let text = "let x = #\"hello\"#""##
        let violations = UnneededExtendedStringDelimiterRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.isEmpty)
    }

    @Test
    func checksAnActualExtendedLiteralInsideStringInterpolation() {
        let source = ##"let text = "outer \(#"inner"#)""##
        let violations = UnneededExtendedStringDelimiterRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 21)
    }

    @Test(arguments: [
        ("let text = #\"hello\"#", 1),
        ("let text = ###\"hello # world\"###", 1),
        ("let text = #\"\"#", 1),
        ("let text = ##\"\"##", 1),
        ("let text = ###\"\"###", 1),
        ("let text = \"\"", 0),
        ("let text = ##\"\"#", 0),
        (##"let text = #"hello\nworld"#"##, 0),
        (##"let text = #"hello \#(name)"#"##, 0),
        (##"let text = #"a "quoted" word"#"##, 0),
        ("let text = #\"\"\"\nhello\nworld\n\"\"\"#", 0),
        ("let regex = #/hello/#", 0),
        ("let text = #\"hello\"", 0),
        ("let text = ##\"hello\"#", 0),
    ])
    func checksOnlySimpleExtendedStrings(source: String, expectedCount: Int) {
        let violations = UnneededExtendedStringDelimiterRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == expectedCount)
    }

    @Test(arguments: [
        "let text = #example(#\"hello\"#)",
        "let text = #example(#\"\"#)",
        "let text = #example((#\"hello\"#, #\"world\"#))",
        "#example(#\"hello\"#)",
        "@Example(#\"hello\"#)\nstruct S {}",
        "@Example(value: #\"hello\"#)\nstruct S {}",
    ])
    func skipsMacroAndAttributeArguments(source: String) {
        let violations = UnneededExtendedStringDelimiterRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.isEmpty)
    }

    @Test
    func doesNotInferTheIntentOfAnAttachedAttribute() {
        let source = "@Example\nstruct S { let value = #\"hello\"# }"
        let violations = UnneededExtendedStringDelimiterRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 2)
        #expect(violations.first?.location.character == 24)
    }

    @Test
    func checksEachSyntacticConditionalCompilationBranch() {
        let source = "#if FIRST\nlet a = #\"hello\"#\n#else\nlet b = ##\"world\"##\n#endif"
        let violations = UnneededExtendedStringDelimiterRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 2)
        #expect(violations.map(\.location.line) == [2, 4])
        #expect(violations.map(\.location.character) == [9, 9])
    }

    @Test
    func disableAndEnableCommandsControlEmptyLiterals() throws {
        let source = """
        let first = #""#
        // swiftlint:disable unneeded_extended_string_delimiter
        let ignored = ##""##
        // swiftlint:enable unneeded_extended_string_delimiter
        let enabledAgain = ###""###
        """
        let configuration = try #require(makeConfig(nil, UnneededExtendedStringDelimiterRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
