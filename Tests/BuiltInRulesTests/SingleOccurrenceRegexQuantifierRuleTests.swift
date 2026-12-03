@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SingleOccurrenceRegexQuantifierRuleTests {
    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "let regex = #/a{1}/#")
        let defaultRule = SingleOccurrenceRegexQuantifierRule()
        let errorRule = try SingleOccurrenceRegexQuantifierRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: SingleOccurrenceRegexQuantifierRule.identifier)) {
            try SingleOccurrenceRegexQuantifierRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "let emoji = \"😀\"; let regex = #/a{1}/#"
        let violations = SingleOccurrenceRegexQuantifierRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 34)
    }

    @Test
    func skipsPatternsWithUnsupportedSyntax() {
        let source = """
        let first = #/a{1}/#
        let range = #/a{1,1}/#
        let digit = ##/0{1}/##
        let anchored = #/^a{1}$/#
        let group = #/(a){1}/#
        let escaped = #/\\d{1}/#
        let characterClass = #/[a]{1}/#
        let unicode = #/é{1}/#
        let option = #/(?i)a{1}/#
        let laterQuantifier = #/a{1}b+/#
        let laterRange = #/a{1}[b-c]{1}/#
        let laterEmptyClass = #/a{1}[^]{1}/#
        let laterLazyQuantifier = #/a{1}b{1}?/#
        let laterEscape = #/a{1}\\d/#
        let text = "a{1}"
        // #/a{1}/#
        """
        let violations = SingleOccurrenceRegexQuantifierRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 3, 4, 7])
    }

    @Test
    func reportsEachSimpleQuantifierWithUTF16Columns() {
        let source = "let emoji = \"😀\"; let regex = #/^a{1}x[ab]{1}[^c]{1}$/#"
        let violations = SingleOccurrenceRegexQuantifierRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 1, 1])
        #expect(violations.map(\.location.character) == [35, 43, 50])
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        let first = #/a{1}/#
        // swiftlint:disable single_occurrence_regex_quantifier
        let ignored = #/preb{1}/#
        // swiftlint:enable single_occurrence_regex_quantifier
        let enabledAgain = #/^[ab]{1}$/#
        """
        let configuration = try #require(makeConfig(nil, SingleOccurrenceRegexQuantifierRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test(arguments: ["let regex = #/a{1}/", "let regex = #/a{1}/##"])
    func skipsMalformedDelimiters(source: String) {
        #expect(SingleOccurrenceRegexQuantifierRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksEachConditionalCompilationBranch() {
        let source = """
        #if FIRST
        let first = #/a{1}/#
        #else
        let second = #/b{1}/#
        #endif
        """
        let violations = SingleOccurrenceRegexQuantifierRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [2, 4])
    }
}
