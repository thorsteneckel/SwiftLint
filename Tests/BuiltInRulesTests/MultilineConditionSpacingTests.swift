@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct MultilineConditionSpacingTests {
    @Test
    func checksSupportedMultilineBodies() {
        let source = """
        if a,
            b {
            work()
        }
        while a,
            b {
            work()
        }
        guard let value = optional,
            value.ready else {
            return
        }
        if first { work() } else if a,
            b {
            work()
        }
        """
        let result = BlankLineAfterMultilineConditionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [3, 7, 11, 15])
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func countsPhysicalLineBreaksSeparately(ending: String) {
        let missing = "if a,\(ending)b {\(ending)work()\(ending)}"
        let present = "if a,\(ending)b {\(ending)\(ending)work()\(ending)}"
        #expect(BlankLineAfterMultilineConditionRule().validate(file: SwiftLintFile(contents: missing)).count == 1)
        #expect(BlankLineAfterMultilineConditionRule().validate(file: SwiftLintFile(contents: present)).isEmpty)
    }

    @Test(arguments: [
        "if a, b {\nwork()\n}",
        "if\na {\nwork()\n}",
        "if a\n{\nwork()\n}",
        "if a,\nb { work() }",
        "if a,\nb {}",
        "if a,\nb {\n\nwork()\n}",
        "if a,\nb {\n// reason\nwork()\n}",
        "if a,\nb { /* reason */\nwork()\n}",
        "if a,\nb {\n\u{00A0}work()\n}",
        "if a,\nb {\n#if DEBUG\nwork()\n#endif\n}",
        "if a,\nb {\n#example()\n}",
        "guard a,\nb else { return }",
        "if a,\nb {",
    ])
    func skipsOutsideTheSelectedScope(source: String) {
        #expect(BlankLineAfterMultilineConditionRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func countsBreaksWithinConditionTokensAndTrivia() {
        let source = """
        if predicate({
            ready
        }) {
            work()
        }
        if first, /* explanation
                     continues */ second {
            work()
        }
        """
        let result = BlankLineAfterMultilineConditionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [4, 8])
    }

    @Test
    func checksConditionalBodyOfIfExpressionButNotPlainElse() {
        let source = """
        let value = if a,
            b {
            1
        } else {
            2
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = BlankLineAfterMultilineConditionRule().validate(file: file)
        #expect(result.map(\.location.line) == [3])
    }

    @Test
    func checksIfInsideMacroArgument() {
        let source = """
        let value = #example({
            if a,
                b {
                work()
            }
        })
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = BlankLineAfterMultilineConditionRule().validate(file: file)
        #expect(result.map(\.location.line) == [4])
    }

    @Test
    func skipsAnIfWhenTheElseBranchHasSyntaxErrors() {
        let source = "if a,\nb {\nwork()\n} else {\nlet value =\n}"
        let file = SwiftLintFile(contents: source)
        #expect(file.syntaxTree.hasError)
        #expect(BlankLineAfterMultilineConditionRule().validate(file: file).isEmpty)
    }

    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "if a,\nb {\nwork()\n}")
        let errorRule = try BlankLineAfterMultilineConditionRule(configuration: ["severity": "error"])
        #expect(BlankLineAfterMultilineConditionRule().validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: BlankLineAfterMultilineConditionRule.identifier)) {
            try BlankLineAfterMultilineConditionRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        if a,
            b {
            work()
        }
        // swiftlint:disable blank_line_after_multiline_condition
        if a,
            b {
            work()
        }
        // swiftlint:enable blank_line_after_multiline_condition
        if a,
            b {
            work()
        }
        """
        let config = try #require(makeConfig(nil, BlankLineAfterMultilineConditionRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [3, 13])
    }
}
