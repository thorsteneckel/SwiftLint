@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct AdjacentStringLiteralPlusRuleTests {
    @Test(arguments: [
        "let value = \"a\" + \"b\"",
        "let value = \"\" + \"b\"",
        "work(\"first\" + \"second\")",
        "func f() -> String { return \"a\" + \"b\" }",
        "let value = (\"a\" + \"b\")",
        "let value = [\"a\" + \"b\"] + [\"c\"]",
        "let value = (\"a\" + \"b\", 1) == (\"ab\", 1)",
        "let value = (text: \"a\" + \"b\", count: 1) == (text: \"ab\", count: 1)",
        "let value = [\"key\": \"a\" + \"b\"] == [\"key\": \"ab\"]",
    ])
    func reportsSimpleSyntax(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(AdjacentStringLiteralPlusRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "let value = \"a\" + \"b\" + \"c\"",
        "let value = (\"a\" + \"b\") + \"c\"",
        "let value = \"a\" + (\"b\" + \"c\")",
        "let value = ((\"a\" + \"b\")) + \"c\"",
        "let value = ((\"a\" + \"b\") as String) + \"c\"",
        "let value = [\"a\" + \"b\" + \"c\"] + [\"d\"]",
        #"let value = "\("a" + "b")""#,
        #"let value = "\("a" + "b")" + "c""#,
        ##"let value = #"a"# + "b""##,
        #"let value = "a\n" + "b""#,
        #"let value = "\(item)" + "b""#,
        "let value = \"a\" /* keep */ + \"b\"",
        "let value = \"a\" + \"b\" // keep",
        "let value = \"a\" + item",
        "@MainActor func f() { let value = \"a\" + \"b\" }",
        "let value = #example(\"a\" + \"b\")",
    ])
    func ignoresExcludedForms(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(AdjacentStringLiteralPlusRule().validate(file: file).isEmpty)
    }

    @Test
    func doesNotAssumeLiteralTypeOrOperatorIdentity() {
        let source = """
        struct Value: ExpressibleByStringLiteral {
            init(stringLiteral: String) {}
        }
        func + (left: Value, right: Value) -> Value { left }
        let value: Value = "a" + "b"
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(AdjacentStringLiteralPlusRule().validate(file: file).count == 1)
    }

    @Test
    func checksAllConditionalBranches() {
        let source = "#if FIRST\nlet a = \"a\" + \"b\"\n#else\nlet b = \"c\" + \"d\"\n#endif"
        let result = AdjacentStringLiteralPlusRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() {
        let source = "// header\r\nlet emoji = \"😀\"; let pair = \"a\" + \"b\"\r\n"
        let result = AdjacentStringLiteralPlusRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 34)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try AdjacentStringLiteralPlusRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "let value = \"a\" + \"b\"")
        #expect(rule.validate(file: file).first?.severity == .error)
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        let first = "a" + "b"
        // swiftlint:disable adjacent_string_literal_plus
        let disabled = "a" + "b"
        // swiftlint:enable adjacent_string_literal_plus
        let last = "a" + "b"
        """
        let config = try #require(makeConfig(nil, AdjacentStringLiteralPlusRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
