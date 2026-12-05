@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct BlankLineBeforeCommentGroupRuleTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func reportsOneGroupBetweenDirectStatements(lineBreak: String) {
        let source = [
            "func f() {",
            "  work()",
            "  // Explain the next action.",
            "  // Keep the group together.",
            "  finish()",
            "}",
        ].joined(separator: lineBreak)
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = BlankLineBeforeCommentGroupRule().validate(file: file)
        #expect(result.count == 1)
        if lineBreak != "\r" {
            #expect(result.first?.location.line == 3)
        }
        #expect(result.first?.location.character == 3)
    }

    @Test(arguments: [
        "func f() {\n    work()\n\n    // Explain the next action.\n    finish()\n}",
        "func f() {\n    // Explain the first action.\n    work()\n}",
        "func f() {\n    work()\n    // Explain the previous action.\n}",
        "func f() {\n    work() // Explain this action.\n    finish()\n}",
        "func f() {\n    work()\n    // Explain the next action.\n\n    finish()\n}",
        "func f() {\n    work()\n    // First.\n\n    // Second.\n    finish()\n}",
        "func f() {\n    work()\n    /// Documentation.\n    finish()\n}",
        "func f() {\n    work()\n    /* Explanation. */\n    finish()\n}",
        "func f() {\n    work()\n    // MARK: Actions.\n    finish()\n}",
        "func f() {\n    work()\n    // swiftlint disable.\n    finish()\n}",
        "func f() {\n    work()\n    // TODO finish this.\n    finish()\n}",
        "func f() {\n    work()\n    // Explain: note.\n    finish()\n}",
        "func f() {\n    work()\n    // Explanation\n    finish()\n}",
        "func f() {\n    let x = 1\n    // Explain the next action.\n    finish()\n}",
        "func f() {\n    work()\n    // Explain the value.\n    let x = 1\n}",
        "func f() {\n    guard ready else { return }\n    // Explain the next action.\n    finish()\n}",
        "@MainActor func f() {\n    work()\n    // Explain the next action.\n    finish()\n}",
        "func f() {\n#if DEBUG\n    work()\n    // Explain the next action.\n    finish()\n#endif\n}",
        "func f() {\n    work(#example())\n    // Explain the next action.\n    finish()\n}",
    ])
    func skipsExcludedAndAmbiguousCases(source: String) {
        #expect(BlankLineBeforeCommentGroupRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsAfterUnicodeOnCRLF() {
        let source = "func f() {\r\n    work(\"😀\")\r\n    // Explain the next action.\r\n    finish()\r\n}"
        let result = BlankLineBeforeCommentGroupRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
        #expect(result.first?.location.character == 5)
    }

    @Test
    func reportsAfterExplicitSemicolon() {
        let source = "func f() {\n    work();\n    // Explain the next action.\n    finish()\n}"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = BlankLineBeforeCommentGroupRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
        #expect(result.first?.location.character == 5)
    }

    @Test
    func separateConditionalCompilationDoesNotSuppressAnEligiblePair() {
        let source = """
        func f() {
        #if DEBUG
            extra()
        #endif
            work()
            // Explain the next action.
            finish()
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = BlankLineBeforeCommentGroupRule().validate(file: file)
        #expect(result.map(\.location.line) == [6])
    }

    @Test
    func honorsSeverityAndDisableCommands() throws {
        let source = """
        func first() {
            work()
            // Explain the next action.
            finish()
        }
        // swiftlint:disable blank_line_before_comment_group
        func ignored() {
            work()
            // Explain the next action.
            finish()
        }
        // swiftlint:enable blank_line_before_comment_group
        func last() {
            work()
            // Explain the next action.
            finish()
        }
        """
        let errorRule = try BlankLineBeforeCommentGroupRule(configuration: ["severity": "error"])
        let direct = errorRule.validate(file: SwiftLintFile(contents: source))
        #expect(direct.count == 3)
        #expect(direct.allSatisfy { $0.severity == .error })
        let config = try #require(makeConfig(nil, BlankLineBeforeCommentGroupRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [3, 15])
    }
}
