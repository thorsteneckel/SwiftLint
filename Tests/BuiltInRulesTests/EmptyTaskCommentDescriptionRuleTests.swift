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

    @Test(arguments: [
        "// TODO(alex)",
        "// TODO(A_1-b):",
        "let value = 1 // TODO(user):  ",
        "// FIXME(alex):",
        "// FIXME(@alex):",
        "// TODO(@alex)",
    ])
    func reportsSimpleAuthorMarkersOnlyWhenEnabled(source: String) throws {
        let file = SwiftLintFile(contents: source)
        #expect(EmptyTaskCommentDescriptionRule().validate(file: file).isEmpty)
        let rule = try EmptyTaskCommentDescriptionRule(configuration: ["checks_empty_author_marker": true])
        #expect(rule.validate(file: file).count == 1)
    }

    @Test(arguments: [
        "// TODO(alex): describe the task",
        "// TODO(alex) describe the task",
        "// TODO():",
        "// TODO(alex",
        "// TODO(alex space):",
        "// TODO(áléx):",
        "// FIXME(@):",
        "// FIXME(@@alex):",
        "// FIXME(@alex): describe",
        "// todo(alex):",
        "// TODOS(alex):",
        "// note TODO(alex):",
        "/// TODO(alex):",
        "/* TODO(alex): */",
        "let text = \"// TODO(alex):\"",
    ])
    func skipsUnsupportedAndDescribedAuthorMarkers(source: String) throws {
        let rule = try EmptyTaskCommentDescriptionRule(configuration: ["checks_empty_author_marker": true])
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func checksAuthorMarkersForPhysicalLineEndings(newline: String) throws {
        let source = ["// header", "// TODO(alex):", "let value = 1"].joined(separator: newline)
        let rule = try EmptyTaskCommentDescriptionRule(configuration: ["checks_empty_author_marker": true])
        #expect(rule.validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test
    func authorMarkersInConditionalCompilationAreChecked() throws {
        let source = "#if FIRST\n// TODO(alex)\n#else\n// TODO(bob):\n#endif"
        let rule = try EmptyTaskCommentDescriptionRule(configuration: ["checks_empty_author_marker": true])
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 4])
    }

    @Test
    func authorMarkerReportsUTF16Column() throws {
        let prefix = "let emoji = \"😀\"; // "
        let rule = try EmptyTaskCommentDescriptionRule(configuration: ["checks_empty_author_marker": true])
        let result = rule.validate(file: SwiftLintFile(contents: prefix + "TODO(alex):"))
        #expect(result.count == 1)
        #expect(result.first?.location.character == prefix.utf16.count + 1)
    }

    @Test
    func authorMarkerDisableNextHasSuperfluousCounterexample() throws {
        let rule = try EmptyTaskCommentDescriptionRule(configuration: ["checks_empty_author_marker": true])
        let config = try #require(makeConfig(["checks_empty_author_marker": true],
                                             EmptyTaskCommentDescriptionRule.identifier))
        for (comment, hasFinding) in [("// TODO(alex):", true), ("// TODO(alex): implement", false)] {
            let source = "// swiftlint:disable:next empty_task_comment_description\n" + comment
            let file = SwiftLintFile(contents: source)
            #expect(rule.validate(file: file).count == (hasFinding ? 1 : 0))
            let result = violations(Example(code: source), config: config)
            #expect(result.map(\.ruleIdentifier) == (hasFinding ? [] : ["superfluous_disable_command"]))
        }
    }

    @Test
    func authorMarkerConfigurationPreservesSeverityAndAtomicity() throws {
        let shorthand = try EmptyTaskCommentDescriptionRule(configuration: "error")
        #expect(shorthand.validate(file: SwiftLintFile(contents: "// TODO:")).first?.severity == .error)
        #expect(throws: Issue.nothingApplied(ruleID: EmptyTaskCommentDescriptionRule.identifier)) {
            try EmptyTaskCommentDescriptionRule(configuration: 42)
        }
        var config = TaskDescriptionConfiguration<EmptyTaskCommentDescriptionRule>()
        try config.apply(configuration: ["severity": "error", "checks_empty_author_marker": true])
        #expect(config.severity == .error)
        #expect(config.checksEmptyAuthorMarker)
        #expect(throws: Issue.invalidConfiguration(ruleID: EmptyTaskCommentDescriptionRule.identifier)) {
            try config.apply(configuration: ["severity": "warning", "checks_empty_author_marker": "yes"])
        }
        #expect(config.severity == .error)
        #expect(config.checksEmptyAuthorMarker)
        #expect(throws: Issue.invalidConfiguration(ruleID: EmptyTaskCommentDescriptionRule.identifier)) {
            try config.apply(configuration: ["severity": "invalid", "checks_empty_author_marker": false])
        }
        #expect(config.severity == .error)
        #expect(config.checksEmptyAuthorMarker)
        try config.apply(configuration: "warning")
        try config.apply(configuration: ["checks_empty_author_marker": false])
        #expect(config.severity == .warning)
        #expect(!config.checksEmptyAuthorMarker)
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
