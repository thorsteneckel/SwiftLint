@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct MultilineBlockCommentStyleRuleTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func reportsStandaloneBlocksAfterCode(lineBreak: String) {
        let source = ["let value = 1", "/*", " * Hello 😀.", " * Second line.", " */", "let next = 2"]
            .joined(separator: lineBreak)
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(MultilineBlockCommentStyleRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "/*\n Header.\n*/\nlet value = 1",
        "#!/usr/bin/env swift\n/*\n Header.\n*/\nlet value = 1",
        "/*\n Header only.\n*/",
        "/*\n First header.\n*/\n/*\n Second header.\n*/\nlet value = 1",
        "let value = 1\n/* Single line. */",
        "let value = /*\n Inline.\n */ 1",
        "let value = 1\n/*\n Inline on closing line.\n */; let next = 2",
        "let value = 1\n/**\n Documentation.\n */",
        "let value = 1\n/*\n outer /* nested */ text\n */",
        "let value = 1\n/*\n Copyright 2026 Example.\n */",
        "let value = 1\n/*\n SPDX-License-Identifier: MIT\n */",
        "let value = 1\n/*:\n Playground prose.\n */",
        "let value = 1\n/*#-editable-code\n editor\n */",
        "let value = 1\n/*\n swiftlint:disable all\n */",
        "let value = 1\n/*\n swift-format-ignore: File\n */",
        "let value = 1\n/*\n sourcery:skip\n */",
        "let value = 1\n/*\n Unterminated",
        "let text = \"/* not a comment */\"",
        "let pattern = #/[/][*]x[*][/]/#",
    ])
    func skipsHeadersInlineAndExcludedForms(source: String) {
        #expect(MultilineBlockCommentStyleRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsStandaloneCommentAtEndOfFile() {
        let file = SwiftLintFile(contents: "let value = 1\n/*\n Final note.\n */")
        #expect(MultilineBlockCommentStyleRule().validate(file: file).count == 1)
    }

    @Test
    func commentAfterImportIsNotConsideredAFileHeader() {
        let file = SwiftLintFile(contents: "import Foundation\n/*\n Header-like text.\n */")
        #expect(MultilineBlockCommentStyleRule().validate(file: file).count == 1)
    }

    @Test
    func reportsMultipleCommentsAndBothConditionalBranches() {
        let source = """
        let value = 1
        #if FIRST
        /*
         First.
         */
        #else
        /*
         Second.
         */
        #endif
        """
        let result = MultilineBlockCommentStyleRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [3, 7])
    }

    @Test
    func reportsPositionAfterUnicodeWithCRLF() {
        let source = "let emoji = \"😀\"\r\n  /*\r\n Note.\r\n */\r\n"
        let result = MultilineBlockCommentStyleRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 3)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try MultilineBlockCommentStyleRule(configuration: ["severity": "error"])
        let source = "let value = 1\n/*\n Note.\n */"
        #expect(rule.validate(file: SwiftLintFile(contents: source)).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: MultilineBlockCommentStyleRule.identifier)) {
            try MultilineBlockCommentStyleRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        let value = 1
        // swiftlint:disable:next multiline_block_comment_style
        /*
         Hidden.
         */
        // swiftlint:disable multiline_block_comment_style
        /*
         Also hidden.
         */
        // swiftlint:enable multiline_block_comment_style
        /*
         Visible.
         */
        """
        let config = try #require(makeConfig(nil, MultilineBlockCommentStyleRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 11)
    }
}
