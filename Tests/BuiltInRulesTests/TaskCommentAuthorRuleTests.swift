@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct TaskCommentAuthorRuleTests {
    private let config = ["markers": ["TODO", "FIXME"]]

    @Test
    func defaultAndEmptyMarkersProduceNoFindings() throws {
        let file = SwiftLintFile(contents: "// TODO: missing\n// FIXME(): missing")
        #expect(TaskCommentAuthorRule().validate(file: file).isEmpty)
        let rule = try TaskCommentAuthorRule(configuration: ["markers": [] as [String]])
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test(arguments: [
        "// TODO(alex): description",
        "// FIXME(@alice-2):",
        "// TODO(A_1): description",
        "// TODO(@A): description",
    ])
    func acceptsSelectedHandles(source: String) throws {
        let rule = try TaskCommentAuthorRule(configuration: config)
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: [
        "// TODO:",
        "//TODO:A",
        "// FIXME: missing",
        "// TODO(): missing",
        "// TODO(@): missing",
        "// TODO(1alice): missing",
        "// TODO(alice smith): missing",
        "// TODO(é): missing",
        "// TODO(a.b): missing",
        "// TODO(@@alice): missing",
        "// TODO(alex(bob): missing",
    ])
    func reportsMissingOrInvalidHandles(source: String) throws {
        let rule = try TaskCommentAuthorRule(configuration: config)
        #expect(rule.validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test(arguments: [
        "// TODO",
        "// TODO(alex)",
        "// TODO(alex) missing",
        "// TODO(alex): missing",
        "// todo: missing",
        "// TODOS: missing",
        "// TODO (alex): missing",
        "// note TODO: missing",
        "/// TODO: missing",
        "//// TODO: missing",
        "/* TODO: missing */",
        "let text = \"// TODO: missing\"",
        "//\u{0301}TODO: missing",
    ])
    func ignoresUnselectedForms(source: String) throws {
        let rule = try TaskCommentAuthorRule(configuration: config)
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func respectsEnabledMarkersAndDoesNotDuplicateResults() throws {
        let rule = try TaskCommentAuthorRule(configuration: ["markers": ["TODO", "TODO"]])
        let file = SwiftLintFile(contents: "// TODO: missing\n// FIXME: ignored")
        #expect(rule.validate(file: file).count == 1)
    }

    @Test
    func reportsMarkerAfterEmojiOnCRLFLine() throws {
        let rule = try TaskCommentAuthorRule(configuration: config)
        let source = "// header\r\nlet emoji = \"😀\"; // TODO: missing\r\n"
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 22)
    }

    @Test(arguments: ["\u{2003}", "\u{00A0}"])
    func reportsMarkerAfterNonASCIIWhitespaceAtEndOfFile(whitespace: String) throws {
        let rule = try TaskCommentAuthorRule(configuration: config)
        let file = SwiftLintFile(contents: "//\(whitespace)TODO: missing")
        let result = rule.validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 1)
        #expect(result.first?.location.character == 4)
    }

    @Test
    func checksWrittenConditionalBranchesAndMacroArguments() throws {
        let rule = try TaskCommentAuthorRule(configuration: config)
        let source = """
        #if FIRST
        // TODO: missing
        #else
        #example(
          // FIXME: missing
          value
        )
        #endif
        """
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 5])
    }

    @Test
    func validatesMarkersAndSeverity() throws {
        let scalar = try TaskCommentAuthorRule(configuration: ["markers": "TODO"])
        #expect(scalar.validate(file: SwiftLintFile(contents: "// TODO: missing")).count == 1)
        let rule = try TaskCommentAuthorRule(configuration: ["markers": ["TODO"], "severity": "error"])
        let file = SwiftLintFile(contents: "// TODO: missing")
        #expect(rule.validate(file: file).first?.severity == .error)
        for invalid in ["todo", "XXX", "", "BAD"] {
            #expect(throws: Issue.invalidConfiguration(ruleID: TaskCommentAuthorRule.identifier)) {
                try TaskCommentAuthorRule(configuration: ["markers": [invalid]])
            }
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: TaskCommentAuthorRule.identifier)) {
            try TaskCommentAuthorRule(configuration: ["markers": true])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        // TODO: first
        // swiftlint:disable task_comment_author
        // TODO: hidden
        // swiftlint:enable task_comment_author
        // FIXME: last
        """
        let configuration = try #require(makeConfig(config, TaskCommentAuthorRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test
    func disableNextAppliesToTheCommentLine() throws {
        let source = """
        // swiftlint:disable:next task_comment_author
        // TODO: hidden
        // FIXME: reported
        """
        let configuration = try #require(makeConfig(config, TaskCommentAuthorRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
    }
}
