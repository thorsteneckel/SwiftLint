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
        if lineBreak != "\r" {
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
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 27)
    }

    @Test
    func checksStatementsInsideConditionalCompilation() {
        let source = "#if DEBUG\nwork()  // debug note\n#else\nother()  // release note\n#endif"
        let result = InlineStatementCommentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
    }

    @Test(arguments: [
        "struct S {\n    let value = 1  // property\n}",
        "protocol P {\n    var value: Int { get }  // requirement\n}",
        "enum E {\n    case value  // case\n}",
        "struct S {\n    func work() {}  // method\n}",
        "struct S {\n    let value = 1;  // semicolon\n}",
        "struct Outer {\n    struct Inner {}  // nested type\n}",
        "struct S {\n    var value = if flag { 1 } else { 2 }  // initializer\n}",
    ])
    func reportsMemberCommentsOnce(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = InlineStatementCommentRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
    }

    @Test
    func checksMemberBranchesButNotConditionalDirectives() {
        let source = """
        struct S {
            #if DEBUG // conditional
            let value = 1 // debug
            #else // conditional
            let value = 2 // release
            #endif // conditional
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = InlineStatementCommentRule().validate(file: file)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [3, 5])
    }

    @Test
    func checksMembersInsideNestedConditionalCompilation() {
        let source = """
        struct S {
            #if DEBUG // outer
            #if os(macOS) // inner
            let value = 1 // property
            #endif // inner
            #endif // outer
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = InlineStatementCommentRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 4)
    }

    @Test
    func checksMemberBetweenSourceLocationDirectives() {
        let source = """
        struct S {
            #sourceLocation(file: "mapped.swift", line: 1)
            let value = 1 // property
            #sourceLocation()
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(InlineStatementCommentRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "struct S {\n    #warning(\"notice\")  // compiler\n}",
        "struct S {\n    #error(\"notice\")  // compiler\n}",
        "struct S {\n    #memberMacro()  // macro\n}",
        "struct S {\n    let value = 1  // swiftlint:disable:this identifier_name\n}",
        "struct S {\n    let value = 1  // swift-format-ignore:next\n}",
        "struct S {\n    let value = 1 /* block */\n}",
        "struct S {\n    let value = 1 /// documentation\n}",
        "struct S {\n    let value = call(1, // argument\n                     2)\n}",
    ])
    func ignoresMemberDirectivesAndUnsupportedComments(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(InlineStatementCommentRule().validate(file: file).isEmpty)
    }

    @Test
    func reportsMethodBodyAndMemberSeparately() {
        let source = """
        struct S {
            func work() {
                perform() // body
            } // member
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = InlineStatementCommentRule().validate(file: file)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [3, 4])
    }

    @Test
    func honorsDisableAndEnableCommandsForMembers() throws {
        let source = """
        struct S {
            let before = 1 // before
            // swiftlint:disable inline_statement_comment
            let disabled = 2 // disabled
            // swiftlint:enable inline_statement_comment
            let after = 3 // after
        }
        """
        let config = try #require(makeConfig(nil, InlineStatementCommentRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 6])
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
