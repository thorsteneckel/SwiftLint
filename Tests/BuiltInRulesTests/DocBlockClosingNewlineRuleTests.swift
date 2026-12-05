@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DocBlockClosingNewlineRuleTests {
    @Test
    func reportsOnlyMultilineDocumentationClosersAfterContent() {
        let source = """
        /**
         Good.
         */
        func first() {}
        /**
         Bad. */
        func second() {}
        /*
         Ordinary. */
        func third() {}
        """
        let violations = DocBlockClosingNewlineRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [6])
    }

    @Test(arguments: [
        "/**\n Summary. */\nfunc work() {}",
        "/**\r\n Summary. */\r\nfunc work() {}",
        "/**\r Summary. */\rfunc work() {}",
    ])
    func recognizesPhysicalLineEndings(source: String) {
        #expect(DocBlockClosingNewlineRule().validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test(arguments: [
        "/** Summary. */\nfunc work() {}",
        "/**\n Summary.\n */\nfunc work() {}",
        "/**\n Summary.\r\n */\nfunc work() {}",
        "/**\n Nested /* block */ content. */\nfunc work() {}",
        "/**\n Copyright 2026 Example. */\nfunc work() {}",
        "/**\n SPDX-License-Identifier: Apache-2.0 */\nfunc work() {}",
        "/*\n Ordinary comment. */\nfunc work() {}",
        "/// Summary.\nfunc work() {}",
        "let text = \"/** comment */\"",
        "/**\n Unterminated",
    ])
    func preservesOtherCommentForms(source: String) {
        #expect(DocBlockClosingNewlineRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsUTF16Column() {
        let source = "/**\n 😀 Summary. */\nfunc work() {}"
        let violations = DocBlockClosingNewlineRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 2)
        #expect(violations.first?.location.character == 14)
    }

    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "/**\n Summary. */\nfunc work() {}")
        let errorRule = try DocBlockClosingNewlineRule(configuration: ["severity": "error"])
        #expect(DocBlockClosingNewlineRule().validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: DocBlockClosingNewlineRule.identifier)) {
            try DocBlockClosingNewlineRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        // swiftlint:disable doc_block_closing_newline
        /**
         Ignored. */
        func first() {}
        // swiftlint:enable doc_block_closing_newline
        /**
         Reported. */
        func second() {}
        """
        let config = try #require(makeConfig(nil, DocBlockClosingNewlineRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.map(\.location.line) == [7])
    }
}
