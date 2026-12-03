@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct InlineStatementCommentRuleTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func reportsOnlyCommentsOnTheStatementLine(lineBreak: String) {
        let source = ["let value = 1  // note", "// standalone", "work()\t// another"].joined(separator: lineBreak)
        let file = SwiftLintFile(contents: source)
        let result = InlineStatementCommentRule().validate(file: file)
        #expect(result.count == 2)
        if lineBreak == "\n" {
            #expect(result.map(\.location.line) == [1, 3])
        }
    }

    @Test(arguments: [
        "call(1, // argument note\n     2)",
        "call(value: { work() }, // closure argument note\n     other: 2)",
        "let value = 1 /* explanation */ // another comment",
        "let value = 1 /// documentation",
        "// standalone\nlet value = 1",
        "let url = \"https://example.com/a//b\"",
        ##"let pattern = #/https?://example[.]com/#"##,
        "let value = 1  // swiftlint:disable:this unused_import",
        "let value = 1  // swift-format-ignore:next",
        "let value = 1  // prefix swiftlint:disable:this unused_import",
        "let value = 1  // NOTE: description",
        "let value = 1  // swiftgen generated file",
        "#warning(\"notice\")  // directive note",
        "#sourceLocation(file: \"file.swift\", line: 1)  // directive note",
    ])
    func ignoresUnsupportedFormsAndDirectives(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(InlineStatementCommentRule().validate(file: file).isEmpty)
    }

    @Test
    func checksACommentAfterAnExplicitSemicolon() {
        let source = "work();  // explanation"
        let result = InlineStatementCommentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
    }

    @Test
    func checksCommentsInNestedClosuresAsStatements() {
        let source = "outer {\n    work()  // closure body\n}"
        let result = InlineStatementCommentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
    }

    @Test
    func checksStatementsInsideClosureArguments() {
        let source = "call({\n    work()  // closure body\n})"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = InlineStatementCommentRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
    }

    @Test
    func reportsTheCommentOffsetAfterUnicodeAndCRLF() {
        let source = "// header\r\nlet emoji = \"😀\"; work()  // note\r\n"
        let result = InlineStatementCommentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.character == 27)
    }

    @Test
    func checksStatementsInsideConditionalCompilation() {
        let source = "#if DEBUG\nwork()  // debug note\n#else\nother()  // release note\n#endif"
        let result = InlineStatementCommentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try InlineStatementCommentRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "work()  // note")
        #expect(rule.validate(file: file).first?.severity == .error)
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        work()  // before
        // swiftlint:disable inline_statement_comment
        work()  // disabled
        // swiftlint:enable inline_statement_comment
        work()  // after
        """
        let config = try #require(makeConfig(nil, InlineStatementCommentRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
