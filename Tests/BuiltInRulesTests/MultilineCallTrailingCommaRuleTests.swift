@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct MultilineCallTrailingCommaRuleTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func recognizesPhysicalLineBreaks(newline: String) {
        let source = ["call(", "  value: 1", ")"].joined(separator: newline)
        let result = MultilineCallTrailingCommaRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        if newline == "\n" {
            #expect(result.first?.location.line == 2)
        }
    }

    @Test
    func checksNestedCallsAndArgumentBoundaries() {
        let source = "outer(value: inner(\n  1\n),\n  second: 2\n)"
        let result = MultilineCallTrailingCommaRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [2, 4])
        #expect(result.map(\.location.character) == [4, 12])
    }

    @Test(arguments: [
        "call(value: 1)",
        "call(value: 1,)",
        "call(\n)",
        "call(\n  value: 1,\n)",
        "call(value:\n  1)",
        "call(block: {\n  work()\n})",
        "call(\"\"\"\ntext\n\"\"\")",
        "let x = (\n  1,\n  2\n)",
        "let x = values[\n  1\n]",
        "#example(call(\n  1\n))",
        "@Example(call(\n  1\n)) var value = 0",
        "call(\n  1",
    ])
    func skipsOtherListsAndMalformedContexts(source: String) {
        #expect(MultilineCallTrailingCommaRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsBeforeCommentWithoutChangingIt() {
        let source = "call(\n  value: 1 // explanation\n)"
        let result = MultilineCallTrailingCommaRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
    }

    @Test
    func recognizesLineBreakInCommentBeforeSeparatingComma() {
        let source = "call(first: 1 /* explanation\ncontinues */, second: 2)"
        #expect(MultilineCallTrailingCommaRule().validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test
    func checksAllCompilerConditionalBranches() {
        let source = """
        #if compiler(>=6.1)
        call(
          1
        )
        #else
        call(
          2
        )
        #endif
        """
        let result = MultilineCallTrailingCommaRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [3, 7])
    }

    @Test
    func lineScopedDisableAppliesAtLastArgument() throws {
        let disabled = "call(\n  1 // swiftlint:disable:this multiline_call_trailing_comma\n)"
        let otherLine = "call(\n  1\n) // swiftlint:disable:this multiline_call_trailing_comma"
        let config = try #require(makeConfig(nil, MultilineCallTrailingCommaRule.identifier,
                                             skipDisableCommandTests: true))
        #expect(violations(Example(code: disabled), config: config).isEmpty)
        let result = violations(Example(code: otherLine), config: config)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try MultilineCallTrailingCommaRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "call(\n  1\n)")
        #expect(MultilineCallTrailingCommaRule().validate(file: file).first?.severity == .warning)
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: MultilineCallTrailingCommaRule.identifier)) {
            try MultilineCallTrailingCommaRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        first(
          1
        )
        // swiftlint:disable multiline_call_trailing_comma
        ignored(
          2
        )
        // swiftlint:enable multiline_call_trailing_comma
        last(
          3
        )
        """
        let config = try #require(makeConfig(nil, MultilineCallTrailingCommaRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 10])
    }
}
