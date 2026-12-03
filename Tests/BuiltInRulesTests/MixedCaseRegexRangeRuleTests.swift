@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct MixedCaseRegexRangeRuleTests {
    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "let regex = #/[A-z]/#")
        let defaultRule = MixedCaseRegexRangeRule()
        let errorRule = try MixedCaseRegexRangeRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: MixedCaseRegexRangeRule.identifier)) {
            try MixedCaseRegexRangeRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        let first = #/[A-z]/#
        // swiftlint:disable mixed_case_regex_range
        let ignored = #/[A-z]/#
        // swiftlint:enable mixed_case_regex_range
        let enabledAgain = #/[A-z]/#
        """
        let configuration = try #require(makeConfig(nil, MixedCaseRegexRangeRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test
    func locationsUseUTF16Columns() {
        let file = SwiftLintFile(contents: "let emoji = \"😀\"; let regex = #/[A-z]/#")
        let violations = MixedCaseRegexRangeRule().validate(file: file)
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 33)
    }

    @Test
    func reportsSimpleConcatenationsAndSkipsUnsupportedSyntax() {
        let source = """
        let first = #/[A-z]/#
        let anchored = #/^[A-z]$/#
        let prefixed = #/pre[A-z]post/#
        let quoted = #/\\Q[A-z]\\E/#
        let set = #/[A-z&&[a-z]]/#
        let second = ##/[A-z]/##
        let quantified = #/[A-z]+/#
        let laterClass = #/[A-z][a-z]/#
        let laterNegatedClass = #/[^A-z][a-z]/#
        let negatedQuantifier = #/[^A-z]+/#
        let laterEscape = #/[A-z]\\d/#
        let earlierEscape = #/\\d[A-z]/#
        let text = "[A-z]"
        let regexAsText = "#/[A-z]/#"
        // #/[A-z]/#
        """
        let violations = MixedCaseRegexRangeRule().validate(file: SwiftLintFile(contents: source))
            .sorted { $0.location < $1.location }
        #expect(violations.map(\.location.line) == [1, 2, 3, 6])
    }

    @Test
    func reportsEachClassWithUTF16Columns() {
        let source = "let emoji = \"😀\"; let regex = #/^[A-z]prefix[^A-z][^A-z]$/#"
        let violations = MixedCaseRegexRangeRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 1, 1])
        #expect(violations.map(\.location.character) == [34, 45, 51])
    }

    @Test
    func reportsStandaloneAndMixedNegatedClasses() {
        let source = """
        let negated = #/[^A-z]/#
        let mixed = #/^[A-z]middle[^A-z]$/#
        let bothNegated = #/[^A-z][^A-z]/#
        """
        let violations = MixedCaseRegexRangeRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 2, 2, 3, 3])
    }

    @Test(arguments: ["let regex = #/[A-z]/", "let regex = #/[A-z]/##"])
    func malformedDelimitersAreSkipped(source: String) {
        #expect(MixedCaseRegexRangeRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }
}
