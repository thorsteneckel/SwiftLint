@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct MultilineTernaryExpressionRuleTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func reportsEachPhysicalLineEnding(lineEnding: String) {
        let source = "let value = ready ?" + lineEnding + "    left : right"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(MultilineTernaryExpressionRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "let value = ready ? left : right",
        "let value =\n    ready ? left : right\n",
        "let value = ready ? \"first\\nsecond\" : other",
        "let value = a ? (b ? c : d) : e",
        "let value = /*\n note */ ready ? left : right",
        "let value = ready ? left : right /*\n note */",
        "let text = \"a ? b : c\"",
        "// a ? b : c",
        "let value = ready ? left :",
    ])
    func ignoresSingleLineAndMalformedExpressions(source: String) {
        #expect(MultilineTernaryExpressionRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: [
        "let value = ready /*\n explanation */ ? left : right",
        "let value = ready ? {\n    work()\n    return 1\n}() : 0",
        "let value = ready ? \"\"\"\nfirst\nsecond\n\"\"\" : other",
    ])
    func countsLineBreaksInsideExpression(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(MultilineTernaryExpressionRule().validate(file: file).count == 1)
    }

    @Test
    func reportsEachMultilineNestedTernary() {
        let source = "let value = outer ? (inner\n    ? first : second) : third"
        let result = MultilineTernaryExpressionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 2])
    }

    @Test
    func reportsQuestionMarkAfterUnicodeAndCRLF() {
        let source = "// header\r\nlet emoji = \"😀\"; let value = ready ?\r\n    left : right"
        let result = MultilineTernaryExpressionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 37)
    }

    @Test
    func checksWrittenConditionalBranches() {
        let source = "#if FIRST\nlet a = ready ?\n    one : two\n#else\nlet b = ready\n    ? one : two\n#endif"
        let result = MultilineTernaryExpressionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 6])
    }

    @Test
    func unknownOperatorContextDoesNotDuplicateAFinding() {
        let source = "let value = left <~> right ?\n    first : second"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = MultilineTernaryExpressionRule().validate(file: file)
        #expect(result.count <= 1)
        #expect(result.allSatisfy { $0.location.line == 1 })
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try MultilineTernaryExpressionRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "let value = ready ?\n    left : right")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: MultilineTernaryExpressionRule.identifier)) {
            try MultilineTernaryExpressionRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        let first = ready
            ? left : right
        // swiftlint:disable multiline_ternary_expression
        let ignored = ready
            ? left : right
        // swiftlint:enable multiline_ternary_expression
        let last = ready
            ? left : right
        """
        let configuration = try #require(makeConfig(nil, MultilineTernaryExpressionRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 8])
    }

    @Test
    func disableNextAppliesToTheQuestionMarkLine() throws {
        let source = """
        let disabled = ready
        // swiftlint:disable:next multiline_ternary_expression
            ? left : right
        let enabled = ready
            ? left : right
        """
        let configuration = try #require(makeConfig(nil, MultilineTernaryExpressionRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 5)
    }
}
