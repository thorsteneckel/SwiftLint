@testable import SwiftLintBuiltInRules
import SwiftLintCore
@testable import SwiftLintFramework
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct TrailingWhitespacePipelineTests {
    private func correct(_ source: String, checkComments: Bool = false) throws -> (String, Int) {
        let file = SwiftLintFile(contents: source)
        let rule = try TrailingWhitespaceRule(configuration: ["ignores_comments": !checkComments])
        let configuration = Configuration(
            rulesMode: .onlyConfiguration([TrailingWhitespaceRule.identifier]),
            allRulesWrapped: [(rule, false)]
        )
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: configuration).collect(into: storage)
        let corrections = linter.correct(using: storage)
        return (file.contents, corrections[TrailingWhitespaceRule.identifier] ?? 0)
    }

    @Test
    func preservesDisabledLongLineAndCRLFBytes() throws {
        let disabled = "/*" + String(repeating: "a", count: 1100) + "*/ let disabled = \"🤵🏼‍♀️\"   "
        let source = [
            "let emoji = \"😀\"  ",
            "// swiftlint:disable:next trailing_whitespace",
            disabled,
            "let enabled = 2 \t",
        ].joined(separator: "\r\n")
        let expected = [
            "let emoji = \"😀\"",
            "// swiftlint:disable:next trailing_whitespace",
            disabled,
            "let enabled = 2",
        ].joined(separator: "\r\n")
        let (result, count) = try correct(source)
        #expect(count == 2)
        #expect(result.utf8.elementsEqual(expected.utf8))
        let (again, secondCount) = try correct(result)
        #expect(secondCount == 0)
        #expect(again.utf8.elementsEqual(result.utf8))
    }

    @Test
    func preservesDisableThisOnCommentWhenCommentsAreChecked() throws {
        let disabled = "let emoji = \"😀\"; // swiftlint:disable:this trailing_whitespace  "
        let source = disabled + "\r\nlet enabled = 1  \r\n"
        let expected = disabled + "\r\nlet enabled = 1\r\n"
        let (result, count) = try correct(source, checkComments: true)
        #expect(count == 1)
        #expect(result.utf8.elementsEqual(expected.utf8))
        let (again, secondCount) = try correct(result, checkComments: true)
        #expect(secondCount == 0)
        #expect(again.utf8.elementsEqual(result.utf8))
    }
}
