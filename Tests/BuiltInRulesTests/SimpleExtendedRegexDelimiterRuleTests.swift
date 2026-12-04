@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SimpleExtendedRegexDelimiterRuleTests {
    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "let regex = #/abc/#")
        let defaultRule = SimpleExtendedRegexDelimiterRule()
        let errorRule = try SimpleExtendedRegexDelimiterRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: SimpleExtendedRegexDelimiterRule.identifier)) {
            try SimpleExtendedRegexDelimiterRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "let emoji = \"😀\"; let regex = #/abc/#"
        let violations = SimpleExtendedRegexDelimiterRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 31)
    }

    @Test
    func checksOnlyWholeSimpleASCIIPatterns() {
        let source = """
        let first = #/abc123/#
        let bare = /abc123/
        let second = ##/A0/##
        let space = #/a b/#
        let punctuation = #/a.b/#
        let characterClass = #/[abc]/#
        let quantified = #/a{1,2}/#
        let group = #/(?i)abc/#
        let slash = #/a/b/#
        let pound = #/a#b/#
        let escaped = #/\\d/#
        let unicode = #/é/#
        let text = "abc123"
        // #/abc/#
        """
        let violations = SimpleExtendedRegexDelimiterRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 3, 5, 6, 7, 8])
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        let first = #/[abc]/#
        // swiftlint:disable simple_extended_regex_delimiter
        let ignored = #/a.b/#
        // swiftlint:enable simple_extended_regex_delimiter
        let enabledAgain = #/(ab|cd)/#
        """
        let configuration = try #require(makeConfig(nil, SimpleExtendedRegexDelimiterRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test(arguments: ["let regex = #/abc/", "let regex = #/abc/##", "let regex = ##/abc/#"])
    func skipsMalformedDelimiters(source: String) {
        #expect(SimpleExtendedRegexDelimiterRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: ["let regex = #/[/#", "let regex = #/*/#", "let regex = #/a{2,1}/#"])
    func skipsInvalidRegexPatterns(source: String) {
        #expect(SimpleExtendedRegexDelimiterRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsWhenBareSlashWouldRequireAdditionalWhitespace() {
        let source = "let regex=#/a/#"
        let violations = SimpleExtendedRegexDelimiterRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.character == 11)
    }

    @Test
    func checksEachConditionalCompilationBranch() {
        let source = """
        #if FIRST
        let first = #/abc/#
        #else
        let second = #/def/#
        #endif
        """
        let violations = SimpleExtendedRegexDelimiterRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [2, 4])
    }
}
