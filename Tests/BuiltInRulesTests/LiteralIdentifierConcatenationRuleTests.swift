@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct LiteralIdentifierConcatenationRuleTests {
    @Test(arguments: [
        "let value = \"hello \" + name",
        "let value = name + \"!\"",
        "let value = \"\" + _name42",
        "print(\"result: \" + value)",
        "let value = (\"a\" + item)",
        "let value = [\"a\" + item] + [other]",
        "let value = (\"a\" + item, 1) == (\"ab\", 1)",
        "let value = (text: \"a\" + item, count: 1) == (text: other, count: 1)",
        "let value = [\"key\": \"a\" + item] == [\"key\": other]",
    ])
    func reportsSelectedForms(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(LiteralIdentifierConcatenationRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "let value = \"a\" + \"b\"",
        "let value = \"a\" + object.name",
        "let value = \"a\" + makeValue()",
        "let value = \"a\" + (item)",
        "let value = \"a\" + item + suffix",
        "let value = (\"a\" + item) + suffix",
        "let value = prefix + (item + \"b\")",
        "let value = ((\"a\" + item) as String) + suffix",
        #"let value = "\(name)" + item"#,
        #"let value = "a\n" + item"#,
        ##"let value = #"a"# + item"##,
        "let value = \"a\" /* note */ + item",
        "let value = \"a\" + item // note",
        "let value = \"a\" + café",
        "@MainActor func f() { let value = \"a\" + item }",
        "let action = { @MainActor in \"a\" + item }",
        "let value = #example(\"a\" + item)",
        #"let value = "\("a" + item)""#,
        "let value = \"a\" +",
    ])
    func ignoresOtherOrAmbiguousForms(source: String) {
        #expect(LiteralIdentifierConcatenationRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func doesNotAssumeTypesOrOperatorIdentity() {
        let source = """
        struct Value: ExpressibleByStringLiteral {
            init(stringLiteral: String) {}
        }
        func + (left: Value, right: Int) -> Value { left }
        let item = 1
        let value: Value = "a" + item
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(LiteralIdentifierConcatenationRule().validate(file: file).count == 1)
    }

    @Test
    func checksAllConditionalBranches() {
        let source = "#if FIRST\nlet a = \"a\" + item\n#else\nlet b = item + \"b\"\n#endif"
        let result = LiteralIdentifierConcatenationRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 4])
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() {
        let source = "// header\r\nlet emoji = \"😀\"; let pair = \"a\" + item\r\n"
        let result = LiteralIdentifierConcatenationRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 34)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try LiteralIdentifierConcatenationRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "let value = \"a\" + item")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: LiteralIdentifierConcatenationRule.identifier)) {
            try LiteralIdentifierConcatenationRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        let first = "a" + one
        // swiftlint:disable literal_identifier_concatenation
        let disabled = "a" + two
        // swiftlint:enable literal_identifier_concatenation
        let last = three + "b"
        """
        let config = try #require(makeConfig(nil, LiteralIdentifierConcatenationRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
