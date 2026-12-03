@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ClosingCallParenthesisIndentationRuleTests {
    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "call(\n    value: 1\n    )")
        let defaultRule = ClosingCallParenthesisIndentationRule()
        let errorRule = try ClosingCallParenthesisIndentationRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: ClosingCallParenthesisIndentationRule.identifier)) {
            try ClosingCallParenthesisIndentationRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func checksNestedCallsAndTrailingClosures() {
        let source = """
        outer(
            inner(
                value: 1
              )
          ) { work() }
        """
        let violations = ClosingCallParenthesisIndentationRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [4, 5])
        #expect(violations.map(\.location.character) == [7, 3])
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func checksPhysicalLineBreaks(newline: String) {
        let source = ["func f() {", "    call(", "        value: 1", "      )", "}"].joined(separator: newline)
        let violations = ClosingCallParenthesisIndentationRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        if newline != "\r\n" {
            #expect(violations.first?.location.line == 4)
        }
        #expect(violations.first?.location.character == 7)
    }

    @Test
    func ignoresInlineArgumentsAndTabs() {
        let source = """
        call(value: 1,
             other: 2
             )
        \tcall(
        \t    value: 1
        \t    )
        """
        #expect(ClosingCallParenthesisIndentationRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func ignoresByteOrderMarkWhenMeasuringFirstLineIndentation() {
        let source = "\u{FEFF}    call(\n        value: 1\n    )"
        #expect(ClosingCallParenthesisIndentationRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
        let misaligned = "\u{FEFF}    call(\n        value: 1\n      )"
        #expect(ClosingCallParenthesisIndentationRule().validate(file: SwiftLintFile(contents: misaligned)).count == 1)
    }

    @Test(arguments: ["\u{00A0}", "\u{0B}", "\u{0C}"])
    func ignoresNonSpaceLeadingWhitespace(indentation: String) {
        let source = indentation + "call(\n    value: 1\n  )"
        #expect(ClosingCallParenthesisIndentationRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: ["écrire", "😀call", "変数"])
    func checksUnicodeCallNames(name: String) {
        let source = "    " + name + "(\n        value: 1\n      )"
        #expect(ClosingCallParenthesisIndentationRule().validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test
    func disablesAndEnablesReporting() throws {
        let source = """
        first(
            value: 1
            )
        // swiftlint:disable closing_call_parenthesis_indentation
        ignored(
            value: 1
            )
        // swiftlint:enable closing_call_parenthesis_indentation
        last(
            value: 1
            )
        """
        let config = try #require(makeConfig(nil, ClosingCallParenthesisIndentationRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [3, 11])
    }
}
