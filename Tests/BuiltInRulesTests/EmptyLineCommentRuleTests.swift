@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct EmptyLineCommentRuleTests {
    @Test
    func reportsPositionAfterUnicodeWithCRLF() {
        let source = "let first = 1\r\nlet emoji = \"😀\"; //\r\n"
        let result = EmptyLineCommentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 19)
    }

    @Test
    func reportsIsolatedAndInlineEmptyComments() {
        let source = """
        let first = 1
        //
        let second = 2
        let inline = 3 //

        // Header
        //
        // Details
        let text = "//"
        ///
        let third = 3
        """
        let violations = EmptyLineCommentRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [2, 4])
    }

    @Test(arguments: [
        "// Header\n//\n// Details",
        "//\n// Header",
        "// Header\n//",
        "/* Header */\n//",
        "//\n/** Header */",
        "/* Header */ //",
        "\u{FEFF}//\n// Header",
        "\u{0C}//\n// Header",
        "\u{00A0}//\n// Header",
        "///\n/// Description",
        "//// A banner",
        "////////////////",
        "/* */",
        "let text = \"//\"",
    ])
    func preservesCommentGroupsDocumentationAndBanners(source: String) {
        #expect(EmptyLineCommentRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "let emoji = \"😀\"; //"
        let violations = EmptyLineCommentRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 19)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func groupsAcrossLineEndings(lineBreak: String) {
        let grouped = ["// Header", "//", "// Details"].joined(separator: lineBreak)
        let isolated = ["let first = 1", "//", "let second = 2"].joined(separator: lineBreak)
        #expect(EmptyLineCommentRule().validate(file: SwiftLintFile(contents: grouped)).isEmpty)
        let result = EmptyLineCommentRule().validate(file: SwiftLintFile(contents: isolated))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func handlesAdjacentMultilineBlockComments(lineBreak: String) {
        let adjacent = ["/* Header", "continued", "end */", "//", "let next = 1"].joined(separator: lineBreak)
        let separated = ["/* Header", "end */", "let first = 1", "//", "let second = 2"].joined(separator: lineBreak)
        #expect(EmptyLineCommentRule().validate(file: SwiftLintFile(contents: adjacent)).isEmpty)
        let result = EmptyLineCommentRule().validate(file: SwiftLintFile(contents: separated))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 4)
    }

    @Test
    func nextDirectiveAndSuperfluousCheck() throws {
        let directive = "// swiftlint:disable:next empty_line_comment\n"
        let suppressed = directive + "let ignored = 1 //"
        let superfluous = directive + "let retained = 1"
        let rule = EmptyLineCommentRule()
        #expect(rule.validate(file: SwiftLintFile(contents: suppressed)).count == 1)
        #expect(rule.validate(file: SwiftLintFile(contents: superfluous)).isEmpty)
        let config = try #require(makeConfig(nil, EmptyLineCommentRule.identifier))
        #expect(violations(Example(code: suppressed), config: config).isEmpty)
        #expect(violations(Example(code: superfluous), config: config).map(\.ruleIdentifier) ==
                ["superfluous_disable_command"])
    }

    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "let value = 1 //")
        let errorRule = try EmptyLineCommentRule(configuration: ["severity": "error"])
        #expect(EmptyLineCommentRule().validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: EmptyLineCommentRule.identifier)) {
            try EmptyLineCommentRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        func f() {
            let first = 1 //
            // swiftlint:disable empty_line_comment
            let ignored = 2 //
            // swiftlint:enable empty_line_comment
            let enabled = 3 //
        }
        """
        let config = try #require(makeConfig(nil, EmptyLineCommentRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 6])
    }
}
