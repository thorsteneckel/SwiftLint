@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SemicolonSpacingRuleTests {
    @Test(arguments: [
        "work();finish()",
        "work() ; finish()",
        "work() ;finish()",
        "work();  finish()",
        "work();\tfinish()",
        "work()\t; finish()",
        "let first = 1;let second = 2",
        "struct Box { let first = 1;let second = 2 }",
        "let closure = { work();finish() }",
        "for value in values { work(value);finish() }",
        "switch value { case 0: work();finish(); default: break }",
    ])
    func reportsSpacingBetweenAdjacentItems(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SemicolonSpacingRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "work(); finish()",
        "work();\nfinish()",
        "work();\r\nfinish()",
        "work();\rfinish()",
        "work(); // note\nfinish()",
        "work() /* note */;finish()",
        "work();/* note */finish()",
        "work(); /* outer /* nested */ note */ finish()",
        "work()\u{00A0};finish()",
        "work();\u{00A0}finish()",
        "let text = \"a;b\"",
        "let text = #\"a;b\"#",
        "let regex = #/a;b/#",
        "// work();finish()",
        "for value in values { work(value); finish() }",
        "switch value { case 0: work(); case 1: finish(); default: break }",
        "work();\n#if FIRST\nfinish()\n#endif",
        "work();",
    ])
    func ignoresOtherOrAmbiguousForms(source: String) {
        #expect(SemicolonSpacingRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsEachInvalidSeparatorInAChain() {
        let result = SemicolonSpacingRule().validate(file: SwiftLintFile(contents: "a();b();c()"))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.character).sorted() == [4, 8])
    }

    @Test
    func checksStatementsInsideStringInterpolation() {
        let source = #"let text = "\({ work();finish(); return 1 }())""#
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SemicolonSpacingRule().validate(file: file).count == 1)
    }

    @Test
    func skipsMalformedAdjacentItems() {
        let file = SwiftLintFile(contents: "func broken() { work( ;finish() }")
        #expect(file.syntaxTree.hasError)
        #expect(SemicolonSpacingRule().validate(file: file).isEmpty)
    }

    @Test
    func checksWrittenConditionalBranches() {
        let source = "#if FIRST\nwork();finish()\n#else\nstart();stop()\n#endif"
        let result = SemicolonSpacingRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 4])
    }

    @Test
    func checksSourceLocationWithoutTreatingDirectivesAsStatements() {
        let source = "#sourceLocation(file: \"generated.swift\", line: 42)\nwork();finish()\n#sourceLocation()"
        let result = SemicolonSpacingRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() {
        let source = "// header\r\nlet emoji = \"😀\";next()\r\n"
        let result = SemicolonSpacingRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 17)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try SemicolonSpacingRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "work();finish()")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: SemicolonSpacingRule.identifier)) {
            try SemicolonSpacingRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        first();next()
        // swiftlint:disable semicolon_spacing
        ignored();next()
        // swiftlint:enable semicolon_spacing
        last();next()
        """
        let configuration = try #require(makeConfig(nil, SemicolonSpacingRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test
    func disableNextAppliesToTheSemicolonLine() throws {
        let source = """
        // swiftlint:disable:next semicolon_spacing
        ignored();next()
        last();next()
        """
        let configuration = try #require(makeConfig(nil, SemicolonSpacingRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
    }
}
