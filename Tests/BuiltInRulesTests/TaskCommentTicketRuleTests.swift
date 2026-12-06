@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct TaskCommentTicketRuleTests {
    private let config = ["ticket_prefixes": ["ABC", "IOS2"]]

    @Test
    func defaultAndEmptyPrefixesProduceNoFindings() throws {
        let file = SwiftLintFile(contents: "// TODO: no ticket\n// FIXME:")
        #expect(TaskCommentTicketRule().validate(file: file).isEmpty)
        let rule = try TaskCommentTicketRule(configuration: ["ticket_prefixes": [] as [String]])
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test(arguments: ["// TODO: ABC-123 text", "// FIXME: IOS2-0", "//TODO:\u{00A0}ABC-1"])
    func acceptsConfiguredTicketTokens(source: String) throws {
        let rule = try TaskCommentTicketRule(configuration: config)
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: [
        "// TODO:",
        "// FIXME: description",
        "// TODO: ABC-",
        "// TODO: ABC-123x",
        "// TODO: ABC-123, description",
        "// TODO: XABC-123",
        "// TODO: ABC-١",
        "// TODO: [ABC-123]",
        "// TODO: https://example.com/issues/123",
        "// TODO: description ABC-123",
        "// TODO:\n// ABC-123 description",
    ])
    func reportsMissingOrUnsupportedTicketTokens(source: String) throws {
        let rule = try TaskCommentTicketRule(configuration: config)
        #expect(rule.validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test(arguments: [
        "// TODO",
        "// todo: missing",
        "// TODOS: missing",
        "// note TODO: missing",
        "/// TODO: missing",
        "/* TODO: missing */",
        "let text = \"// TODO: missing\"",
        "//\u{0301}TODO: missing",
    ])
    func ignoresOtherForms(source: String) throws {
        let rule = try TaskCommentTicketRule(configuration: config)
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsMarkerAfterEmojiWithCRLF() throws {
        let rule = try TaskCommentTicketRule(configuration: config)
        let source = "// header\r\nlet emoji = \"😀\"; // TODO: missing\r\n"
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 22)
    }

    @Test
    func checksAllConditionalBranches() throws {
        let rule = try TaskCommentTicketRule(configuration: config)
        let source = "#if FIRST\n// TODO: missing\n#else\n// FIXME: missing\n#endif"
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 4])
    }

    @Test
    func checksURLsAndAuthorForms() throws {
        let rule = try TaskCommentTicketRule(configuration: [
            "ticket_prefixes": ["ABC"],
            "ticket_url_patterns": ["https://tracker[.]example/issues/[0-9]+"],
        ])
        for source in ["// TODO(alex): ABC-1", "// FIXME(@alex): https://tracker.example/issues/12"] {
            #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
        }
        for source in [
            "// TODO(alex): missing",
            "// FIXME: https://tracker.example/issues/12x",
            "// TODO: https://tracker.example/issues/12,",
            "// TODO: xhttps://tracker.example/issues/12",
        ] {
            #expect(rule.validate(file: SwiftLintFile(contents: source)).count == 1)
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: TaskCommentTicketRule.identifier)) {
            try TaskCommentTicketRule(configuration: ["ticket_url_patterns": ["["]])
        }
    }

    @Test
    func urlPatternsMatchEntireTokenAndValidateWrappedExpression() throws {
        let rule = try TaskCommentTicketRule(configuration: [
            "ticket_url_patterns": ["https://t[.]example/1|https://t[.]example/12"],
        ])
        #expect(rule.validate(file: SwiftLintFile(contents: "// TODO: https://t.example/12")).isEmpty)
        #expect(rule.validate(file: SwiftLintFile(contents: "// TODO: https://t.example/123")).count == 1)
        #expect(throws: Issue.invalidConfiguration(ruleID: TaskCommentTicketRule.identifier)) {
            try TaskCommentTicketRule(configuration: ["ticket_url_patterns": ["(?x)#comment"]])
        }
    }

    @Test
    func validatesPrefixesAndSeverity() throws {
        let scalar = try TaskCommentTicketRule(configuration: ["ticket_prefixes": "ABC"])
        #expect(scalar.validate(file: SwiftLintFile(contents: "// TODO: ABC-1")).isEmpty)
        let rule = try TaskCommentTicketRule(configuration: ["ticket_prefixes": ["ABC"], "severity": "error"])
        #expect(rule.validate(file: SwiftLintFile(contents: "// TODO: missing")).first?.severity == .error)
        for invalid in ["", "abc", "1ABC", "ABC-", "ÄBC"] {
            #expect(throws: Issue.invalidConfiguration(ruleID: TaskCommentTicketRule.identifier)) {
                try TaskCommentTicketRule(configuration: ["ticket_prefixes": [invalid]])
            }
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: TaskCommentTicketRule.identifier)) {
            try TaskCommentTicketRule(configuration: ["ticket_prefixes": true])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        // TODO: first
        // swiftlint:disable task_comment_ticket
        // TODO: hidden
        // swiftlint:enable task_comment_ticket
        // FIXME: last
        """
        let configuration = try #require(makeConfig(config, TaskCommentTicketRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
