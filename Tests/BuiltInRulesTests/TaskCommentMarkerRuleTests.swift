@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct TaskCommentMarkerRuleTests {
    @Test
    func defaultsConfigurationAndSeverity() throws {
        let file = SwiftLintFile(contents: "// FIXME: repair")
        let defaultRule = TaskCommentMarkerRule()
        let allowedRule = try TaskCommentMarkerRule(configuration: ["allowed_markers": ["TODO", "FIXME"]])
        let errorRule = try TaskCommentMarkerRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(allowedRule.validate(file: file).isEmpty)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidConfigurationIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: TaskCommentMarkerRule.identifier)) {
            try TaskCommentMarkerRule(configuration: ["allowed_markers": ["UNKNOWN"]])
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: TaskCommentMarkerRule.identifier)) {
            try TaskCommentMarkerRule(configuration: ["allowed_markers": true])
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: TaskCommentMarkerRule.identifier)) {
            try TaskCommentMarkerRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func emptyListDisallowsEveryRecognizedMarker() throws {
        let rule = try TaskCommentMarkerRule(configuration: ["allowed_markers": [] as [String]])
        let source = "// TODO: first\n// FIXME: second\n// XXX: third"
        #expect(rule.validate(file: SwiftLintFile(contents: source)).count == 3)
    }

    @Test
    func checksCommentSectionsWithoutTreatingProseAsAMarker() {
        let source = """
        // FIXME: first
        // XXX: second
        // note FIXME: later
        // FIXMEX: ordinary text
        /// FIXME: documentation
        //// FIXME: banner
        /* FIXME: block */
        let text = "// FIXME: string"
        // note // fixme(author): nested section
        // XXX (author): with a space
        // FIXME
        // FIXMEé: a longer word
        /*
         * XXX: block line
         */
        """
        let violations = TaskCommentMarkerRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 2, 5, 6, 7, 9, 10, 11, 14])
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        // FIXME: first
        // swiftlint:disable task_comment_marker
        // FIXME: ignored
        // swiftlint:enable task_comment_marker
        // FIXME: enabled again
        """
        let config = try #require(makeConfig(nil, TaskCommentMarkerRule.identifier,
                                             skipDisableCommandTests: true))
        let result = TestHelpers.violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test
    func nestedBlocksAndDistinctSectionsAvoidIdentifierAndURLFalsePositives() {
        let source = """
        // FIXME_foo: an identifier
        // FIXME\u{301}: a longer word
        // see https://example.com//FIXME/path
        // see https://example.com/path?go=//FIXME
        /* /* FIXME: nested */ */
        /* outer /* FIXME: nested */ */
        /*** FIXME: documentation */
        // FIXME: first // XXX: second
        """
        let violations = TaskCommentMarkerRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [5, 6, 7, 8, 8])
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "let emoji = \"😀\" // FIXME: repair"
        let violations = TaskCommentMarkerRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 21)
    }

    @Test
    func checksEachConditionalCompilationBranch() {
        let source = """
        #if FIRST
        // FIXME: first
        #else
        // XXX: second
        #endif
        """
        let violations = TaskCommentMarkerRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [2, 4])
    }
}
