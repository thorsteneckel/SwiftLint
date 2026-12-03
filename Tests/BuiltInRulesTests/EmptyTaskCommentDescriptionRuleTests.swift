@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct EmptyTaskCommentDescriptionRuleTests {
    @Test(arguments: ["// TODO:", "//FIXME:", "// \tTODO: \t", "// TODO:\u{00A0}"])
    func reportsSelectedEmptyLineComments(source: String) {
        let result = EmptyTaskCommentDescriptionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
    }

    @Test(arguments: [
        "// TODO: write the migration",
        "// FIXME: #123",
        "// TODO",
        "// TODO(alex):",
        "// todo:",
        "// TODOS:",
        "// FIXMEX:",
        "// note TODO:",
        "//\u{0301}TODO:",
        "// \u{0301}TODO:",
        "// TODO:\u{0301}",
        "/// TODO:",
        "/* TODO: */",
        "let text = \"// TODO:\"",
        ##"let pattern = #/https?://example[.]com/#"##,
    ])
    func ignoresOtherForms(source: String) {
        #expect(EmptyTaskCommentDescriptionRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func ignoresFollowingCommentLines(lineBreak: String) {
        let source = ["// TODO:", "// explanation follows"].joined(separator: lineBreak)
        let result = EmptyTaskCommentDescriptionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        if lineBreak != "\r" {
            #expect(result.first?.location.line == 1)
        }
    }

    @Test
    func reportsMarkerAfterEmojiOnCRLFLine() {
        let source = "// header\r\nlet emoji = \"😀\"; // TODO:\r\n"
        let result = EmptyTaskCommentDescriptionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 22)
    }

    @Test
    func checksAllConditionalBranches() {
        let source = "#if FIRST\n// TODO:\n#else\n// FIXME:\n#endif"
        let result = EmptyTaskCommentDescriptionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
    }

    @Test
    func canOverlapExistingTodoRule() {
        let source = "// FIXME:"
        let file = SwiftLintFile(contents: source)
        #expect(EmptyTaskCommentDescriptionRule().validate(file: file).count == 1)
        #expect(TodoRule().validate(file: file).count == 1)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try EmptyTaskCommentDescriptionRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "// TODO:")
        #expect(rule.validate(file: file).first?.severity == .error)
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        // TODO:
        // swiftlint:disable empty_task_comment_description
        // TODO:
        // swiftlint:enable empty_task_comment_description
        // FIXME:
        """
        let config = try #require(makeConfig(nil, EmptyTaskCommentDescriptionRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
