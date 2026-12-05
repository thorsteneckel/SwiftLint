@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct CompactLiteralRangeSpacingRuleTests {
    @Test(arguments: [
        "let range = 1 ... 3",
        "let range = 1 ..< 3",
        "let range = 0x1 ... 0xA",
        "let range = 1_000 ..< 2_000",
    ])
    func reportsSelectedWrittenForms(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(CompactLiteralRangeSpacingRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "let range = 1...3",
        "let range = 1..<3",
        "let range = 1  ...  3",
        "let range = 1\t...\t3",
        "let range = 1 /* explanation */ ... 3",
        "let range = 1 ... /* explanation */ 3",
        "let range = 1\n    ... 3",
        "let range = -1 ... 3",
        "let range = 1 ... limit",
        "let range = 1...",
        "let range = ...3",
        "let range = 1 ... 2 + 3",
        "let text = \"1 ... 3\"",
        "@MainActor func f() { let range = 1 ... 3 }",
        "#example(1 ... 3)",
    ])
    func ignoresOtherOrAmbiguousForms(source: String) {
        #expect(CompactLiteralRangeSpacingRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksAnExpressionInsideStringInterpolation() {
        let file = SwiftLintFile(contents: "let text = \"\\(1 ... 3)\"")
        #expect(!file.syntaxTree.hasError)
        #expect(CompactLiteralRangeSpacingRule().validate(file: file).count == 1)
    }

    @Test
    func skipsMalformedExpression() {
        let file = SwiftLintFile(contents: "let range = 1 ... (3")
        #expect(file.syntaxTree.hasError)
        #expect(CompactLiteralRangeSpacingRule().validate(file: file).isEmpty)
    }

    @Test
    func checksAllConditionalBranches() {
        let source = "#if FIRST\nlet a = 1 ... 2\n#else\nlet b = 3 ..< 4\n#endif"
        let result = CompactLiteralRangeSpacingRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 4])
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() {
        let source = "// header\r\nlet emoji = \"😀\"; let range = 1 ... 3\r\n"
        let result = CompactLiteralRangeSpacingRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 33)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try CompactLiteralRangeSpacingRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "let range = 1 ... 3")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: CompactLiteralRangeSpacingRule.identifier)) {
            try CompactLiteralRangeSpacingRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        let first = 1 ... 3
        // swiftlint:disable compact_literal_range_spacing
        let disabled = 4 ... 6
        // swiftlint:enable compact_literal_range_spacing
        let last = 7 ..< 9
        """
        let config = try #require(makeConfig(nil, CompactLiteralRangeSpacingRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
