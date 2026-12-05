@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct CompoundExpectConjunctionRuleTests {
    @Test(arguments: [
        "#expect(a && b)",
        "#expect(a && b && c)",
        "#expect(a || b && c)",
        "#expect(indices.contains(i) && array[i] == 1)",
        "#expect(a /* keep */ && b, \"message\")",
    ])
    func reportsOuterConjunctionOnce(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(CompoundExpectConjunctionRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "#expect(a)",
        "#expect(a || b)",
        "#expect((a && b))",
        "#expect(check(a && b))",
        "#require(a && b)",
        "#expect(throws: Error.self) { try work() }",
        "#other(#expect(a && b))",
        "let text = \"#expect(a && b)\"",
    ])
    func ignoresOtherOrNestedForms(source: String) {
        #expect(CompoundExpectConjunctionRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func doesNotAssumeStandardOperatorOrMacroResolution() {
        let source = """
        struct Flag {}
        func && (lhs: Flag, rhs: @autoclosure () -> Flag) -> Flag { lhs }
        #expect(first && second)
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(CompoundExpectConjunctionRule().validate(file: file).count == 1)
    }

    @Test
    func skipsMalformedMacro() {
        let file = SwiftLintFile(contents: "#expect(a && )")
        #expect(file.syntaxTree.hasError)
        #expect(CompoundExpectConjunctionRule().validate(file: file).isEmpty)
    }

    @Test
    func checksAllConditionalBranches() {
        let source = "#if FIRST\n#expect(a && b)\n#else\n#expect(c && d)\n#endif"
        let result = CompoundExpectConjunctionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 4])
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() {
        let source = "// header\r\nlet emoji = \"😀\"; #expect(a && b)\r\n"
        let result = CompoundExpectConjunctionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 19)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try CompoundExpectConjunctionRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "#expect(a && b)")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: CompoundExpectConjunctionRule.identifier)) {
            try CompoundExpectConjunctionRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func first() { #expect(a && b) }
        // swiftlint:disable compound_expect_conjunction
        func disabled() { #expect(c && d) }
        // swiftlint:enable compound_expect_conjunction
        func last() { #expect(e && f) }
        """
        let config = try #require(makeConfig(nil, CompoundExpectConjunctionRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
