@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct EmptyTaskDescriptionParityTests {
    @Test(arguments: ["\n", "\r\n"])
    func reportsUnicodePositionAndRespectsNextDirective(newline: String) throws {
        let prefix = "let emoji = \"😀\"; // "
        let source = [
            "// header",
            prefix + "TODO(alex):",
            "// swiftlint:disable:next empty_task_comment_description",
            "// TODO(bob)",
            "// swiftlint:disable:next empty_task_comment_description",
            "// TODO(carol): implemented",
        ].joined(separator: newline)
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let options = ["checks_empty_author_marker": true]
        let rule = try EmptyTaskCommentDescriptionRule(configuration: options)
        let raw = rule.validate(file: file)
        #expect(raw.count == 2)
        #expect(raw.compactMap(\.location.line).sorted() == [2, 4])
        #expect(raw.first(where: { $0.location.line == 2 })?.location.character == prefix.utf16.count + 1)
        let config = try #require(makeConfig(options, EmptyTaskCommentDescriptionRule.identifier))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(Set(result.map(\.ruleIdentifier)) == ["empty_task_comment_description", "superfluous_disable_command"])
        #expect(result.first(where: { $0.ruleIdentifier == "empty_task_comment_description" })?.location.line == 2)
    }
}
