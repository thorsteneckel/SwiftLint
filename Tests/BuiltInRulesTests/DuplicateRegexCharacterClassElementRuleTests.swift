@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DuplicateRegexCharacterClassElementRuleTests {
    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "let regex = #/[aa]/#")
        let defaultRule = DuplicateRegexCharacterClassElementRule()
        let errorRule = try DuplicateRegexCharacterClassElementRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: DuplicateRegexCharacterClassElementRule.identifier)) {
            try DuplicateRegexCharacterClassElementRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func reportsEachRepeatedElementWithUTF16Columns() {
        let source = "let emoji = \"😀\"; let regex = #/[ababa]/#"
        let violations = DuplicateRegexCharacterClassElementRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 1, 1])
        #expect(violations.map(\.location.character) == [36, 37, 38])
    }

    @Test
    func skipsPatternsWithUnsupportedSyntax() {
        let source = """
        let first = #/[aba]/#
        let differentCase = #/[aA]/#
        let digits = ##/[001]/##
        let anchored = #/^[aa]$/#
        let range = #/[a-aa]/#
        let quoted = #/\\Q[aa]\\E/#
        let nested = #/[aa&&[a]]/#
        let escaped = #/[a\\a]/#
        let unicode = #/[ää]/#
        let quantifier = #/[aa]+/#
        let laterRange = #/[aa][b-cc]/#
        let laterEscape = #/[aa][b\\b]/#
        let text = "[aa]"
        // #/[aa]/#
        """
        let violations = DuplicateRegexCharacterClassElementRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 3, 4])
    }

    @Test
    func reportsDuplicatesSeparatelyInConcatenatedClassesAndAnchors() {
        let source = "let emoji = \"😀\"; let regex = #/^[aab]middle[bb]$/#"
        let violations = DuplicateRegexCharacterClassElementRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 1])
        #expect(violations.map(\.location.character) == [36, 47])
    }

    @Test
    func resetsDuplicateTrackingForEachClass() {
        let source = "let regex = #/[ab]middle[ab]/#"
        #expect(DuplicateRegexCharacterClassElementRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsDuplicatesInNegatedAndMixedClasses() {
        let source = """
        let first = #/[^aba]/#
        let mixed = #/^[aa]middle[^bb]$/#
        let independent = #/[^ab][^ab]/#
        let empty = #/[^]/#
        let laterEmpty = #/[aa][^]/#
        let laterRange = #/[^aa][b-cc]/#
        """
        let violations = DuplicateRegexCharacterClassElementRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 2, 2])
        #expect(violations.map(\.location.character) == [19, 18, 29])
    }

    @Test(arguments: [
        ("let regex = #/[^a]/#", 0),
        ("let regex = #/[^aA]/#", 0),
        ("let regex = #/[^aaaa]/#", 3),
    ])
    func checksNegatedClassesCaseSensitively(source: String, expectedCount: Int) {
        let violations = DuplicateRegexCharacterClassElementRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == expectedCount)
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        let first = #/[aa]/#
        // swiftlint:disable duplicate_regex_character_class_element
        let ignored = #/prefix[bb]/#
        // swiftlint:enable duplicate_regex_character_class_element
        let enabledAgain = #/^[cc]$/#
        """
        let configuration = try #require(makeConfig(nil, DuplicateRegexCharacterClassElementRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test(arguments: ["let regex = #/[aa]/", "let regex = #/[aa]/##"])
    func skipsMalformedDelimiters(source: String) {
        #expect(DuplicateRegexCharacterClassElementRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksEachConditionalCompilationBranch() {
        let source = """
        #if FIRST
        let first = #/[aa]/#
        #else
        let second = #/[bb]/#
        #endif
        """
        let violations = DuplicateRegexCharacterClassElementRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [2, 4])
    }
}
