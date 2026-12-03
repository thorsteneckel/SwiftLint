import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct TrailingWhitespaceRuleTests {
    private func assertCorrection(
        _ contents: String,
        expected: String,
        count: Int,
        configuration: [String: Any] = [:]
    ) throws {
        let rule = try TrailingWhitespaceRule(configuration: configuration)
        let file = SwiftLintFile(contents: contents)
        #expect(rule.validate(file: file).count == count)
        #expect(rule.correct(file: file) == count)
        #expect(file.contents.utf8.elementsEqual(expected.utf8))
    }

    @Test
    func crlfCorrectionPreservesFollowingCode() throws {
        let source = "let a = 1\r\nlet b = 2 \r\nlet c = 34567890\n"
        let expected = "let a = 1\r\nlet b = 2\r\nlet c = 34567890\n"
        try assertCorrection(source, expected: expected, count: 1)
    }

    @Test(arguments: ["\n", "\r", "\r\n"])
    func correctsPhysicalLineEndingsWithUnicode(newline: String) throws {
        let source = "let café = 1 " + newline + "let value = 2\t" + newline
        let expected = "let café = 1" + newline + "let value = 2" + newline
        try assertCorrection(source, expected: expected, count: 2)
    }

    @Test
    func handlesMixedEndingsAndNoFinalNewline() throws {
        let source = "let a = 1 \r\nlet b = 2\t\rlet c = 3  \nlet d = 4 "
        let expected = "let a = 1\r\nlet b = 2\rlet c = 3\nlet d = 4"
        try assertCorrection(source, expected: expected, count: 4)
    }

    @Test
    func respectsEmptyLineAndCommentOptionsWithCRLF() throws {
        let source = "let a = 1 \r\n \t\r\n// comment \r\nlet b = 2 \r\n"
        let defaultExpected = "let a = 1\r\n\r\n// comment \r\nlet b = 2\r\n"
        try assertCorrection(source, expected: defaultExpected, count: 3)

        let ignoredEmptyExpected = "let a = 1\r\n \t\r\n// comment \r\nlet b = 2\r\n"
        try assertCorrection(source, expected: ignoredEmptyExpected, count: 2,
                             configuration: ["ignores_empty_lines": true])

        let checkedCommentsExpected = "let a = 1\r\n\r\n// comment\r\nlet b = 2\r\n"
        try assertCorrection(source, expected: checkedCommentsExpected, count: 4,
                             configuration: ["ignores_comments": false])
    }

    @Test
    func respectsBlockCommentsWithCRLF() throws {
        let source = "let a = 1 \r\n/* first \r\n   second \r\n*/ let b = 2 \r\n"
        let expected = "let a = 1\r\n/* first \r\n   second \r\n*/ let b = 2\r\n"
        try assertCorrection(source, expected: expected, count: 2)
    }

    @Test
    func respectsMultilineLiteralOptionWithCRLF() throws {
        let source = "let text = \"\"\"\r\n    content  \r\n    \"\"\" \r\nlet n = 1 \r\n"
        let expected = "let text = \"\"\"\r\n    content  \r\n    \"\"\" \r\nlet n = 1\r\n"
        try assertCorrection(source, expected: expected, count: 1, configuration: ["ignores_literals": true])

        let defaultExpected = "let text = \"\"\"\r\n    content\r\n    \"\"\"\r\nlet n = 1\r\n"
        try assertCorrection(source, expected: defaultExpected, count: 3)
    }

    @Test
    func withIgnoresEmptyLinesEnabled() {
        // Perform additional tests with the ignores_empty_lines setting enabled.
        // The set of non-triggering examples is extended by a whitespace-indented empty line
        let baseDescription = TrailingWhitespaceRule.description
        let nonTriggeringExamples = baseDescription.nonTriggeringExamples + #examples([" \n"])
        let description = baseDescription.with(nonTriggeringExamples: nonTriggeringExamples)

        verifyRule(description,
                   ruleConfiguration: ["ignores_empty_lines": true, "ignores_comments": true])
    }

    @Test
    func withIgnoresCommentsDisabled() {
        // Perform additional tests with the ignores_comments settings disabled.
        let baseDescription = TrailingWhitespaceRule.description
        let triggeringComments = #examples([
            "// \n",
            "let name: String // \n",
        ])
        let nonTriggeringExamples = baseDescription.nonTriggeringExamples
            .filter { !triggeringComments.contains($0) }
        let triggeringExamples = baseDescription.triggeringExamples + triggeringComments
        let description = baseDescription.with(nonTriggeringExamples: nonTriggeringExamples)
                                         .with(triggeringExamples: triggeringExamples)
        verifyRule(description,
                   ruleConfiguration: ["ignores_empty_lines": false, "ignores_comments": false],
                   commentDoesntViolate: false)
    }

    @Test
    func withIgnoresLiteralsEnabled() {
        // Perform additional tests with the ignores_literals setting enabled.
        // This setting only ignores trailing whitespace inside multiline string literals.
        let baseDescription = TrailingWhitespaceRule.description
        let nonTriggeringExamples = baseDescription.nonTriggeringExamples + #examples([
            "let multiline = \"\"\"\n    content   \n    \"\"\"\n",
        ])
        let triggeringExamples = baseDescription.triggeringExamples + #examples([
            "let codeWithSpace = 123    \n",
            "var number = 42   \n",
        ])
        let description = baseDescription.with(nonTriggeringExamples: nonTriggeringExamples)
                                         .with(triggeringExamples: triggeringExamples)

        verifyRule(description,
                   ruleConfiguration: ["ignores_literals": true])
    }
}
