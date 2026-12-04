@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct EmptyMultilineStringRuleTests {
    @Test
    func reportsPositionAfterUnicodeWithCRLF() {
        let source = "let emoji = \"😀\"\r\nlet text = \"\"\"\r\n\"\"\""
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = EmptyMultilineStringRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 12)
    }

    @Test
    func nextDirectiveAndSuperfluousCheck() throws {
        let directive = "// swiftlint:disable:next empty_multiline_string\n"
        let suppressed = directive + "let text = \"\"\"\n\"\"\""
        let superfluous = directive + "let text = \"value\""
        let rule = EmptyMultilineStringRule()
        #expect(rule.validate(file: SwiftLintFile(contents: suppressed)).count == 1)
        #expect(rule.validate(file: SwiftLintFile(contents: superfluous)).isEmpty)
        let config = try #require(makeConfig(nil, EmptyMultilineStringRule.identifier))
        #expect(violations(Example(code: suppressed), config: config).isEmpty)
        #expect(violations(Example(code: superfluous), config: config).map(\.ruleIdentifier) ==
                ["superfluous_disable_command"])
    }

    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "let text = \"\"\"\n\"\"\"")
        let defaultRule = EmptyMultilineStringRule()
        let errorRule = try EmptyMultilineStringRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: EmptyMultilineStringRule.identifier)) {
            try EmptyMultilineStringRule(configuration: ["severity": "invalid"])
        }
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func reportsEmptyContentForLineEndings(newline: String) {
        let source = ["let text = \"\"\"", "    \"\"\""].joined(separator: newline)
        let violations = EmptyMultilineStringRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 12)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func reportsMultipleEmptyContinuationSegments(newline: String) {
        let source = ["let value = \"\"\"", "    \\", "    \\", "", "    \"\"\""].joined(separator: newline)
        let found = EmptyMultilineStringRule().validate(file: SwiftLintFile(contents: source))
        #expect(found.count == 1)
        #expect(found.first?.location.line == 1)
    }

    @Test
    func skipsWhitespaceNewlinesInterpolationAndExtendedStrings() {
        let source = [
            "let plain = \"\"",
            "let spaces = \"\"\"",
            "  ",
            "\"\"\"",
            "let newline = \"\"\"",
            "",
            "",
            "\"\"\"",
            "let interpolation = \"\"\"",
            "\\(value)",
            "\"\"\"",
            "let extended = #\"\"\"",
            "\"\"\"#",
        ].joined(separator: "\n")
        #expect(EmptyMultilineStringRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: [
        "@Example var text = \"\"\"\n\"\"\"",
        "@available(*, deprecated) func f() { let text = \"\"\"\n\"\"\" }",
        "let closure = { @Sendable in \"\"\"\n\"\"\" }",
        "#example(\"\"\"\n\"\"\")",
    ])
    func skipsAttributedAndMacroContexts(source: String) {
        #expect(EmptyMultilineStringRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksAnUnattributedClosure() {
        let source = "let closure = { () in \"\"\"\n\"\"\" }"
        #expect(EmptyMultilineStringRule().validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        let first = \"\"\"
        \"\"\"
        // swiftlint:disable empty_multiline_string
        let ignored = \"\"\"
        \"\"\"
        // swiftlint:enable empty_multiline_string
        let enabledAgain = \"\"\"
        \"\"\"
        """
        let config = try #require(makeConfig(nil, EmptyMultilineStringRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 7])
    }

    @Test
    func reportsUTF16Column() {
        let source = "let emoji = \"😀\"; let text = \"\"\"\n\"\"\""
        let violations = EmptyMultilineStringRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.character == 30)
    }
}
