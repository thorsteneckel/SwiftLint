@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SingleCharacterRegexClassRuleTests {
    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "let regex = #/[a]/#")
        let defaultRule = SingleCharacterRegexClassRule()
        let errorRule = try SingleCharacterRegexClassRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: SingleCharacterRegexClassRule.identifier)) {
            try SingleCharacterRegexClassRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "let emoji = \"😀\"; let regex = #/[a]/#"
        let violations = SingleCharacterRegexClassRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 33)
    }

    @Test
    func checksOnlyWholeSimplePatterns() {
        let source = """
        let first = #/[a]/#
        let duplicate = #/[aa]/#
        let digit = ##/[0]/##
        let anchored = #/^.+[a]$/#
        let range = #/[a-z]/#
        let escaped = #/[\\d]/#
        let nested = #/[a&&[a]]/#
        let unicode = #/[é]/#
        let option = #/(?i)[a]/#
        let text = "[a]"
        // #/[a]/#
        """
        let violations = SingleCharacterRegexClassRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 3])
    }

    @Test
    func reportsEveryClassInValidatedConcatenations() {
        let source = "let emoji = \"😀\"; let regex = #/prefix[a]suffix[b]/#"
        let violations = SingleCharacterRegexClassRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 2)
        #expect(violations.map(\.location.line) == [1, 1])
        #expect(violations.map(\.location.character) == [39, 48])
    }

    @Test
    func supportsOptionalOuterAnchors() {
        let source = """
        let leading = #/^[a]tail/#
        let trailing = #/head[b]$/#
        let both = #/^[0]$/#
        let neither = #/[a][B]/#
        """
        let violations = SingleCharacterRegexClassRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.map(\.location.line) == [1, 2, 3, 4, 4])
    }

    @Test(arguments: [
        "let regex = #/\\[a]/#",
        "let regex = #/\\Q[a]\\E/#",
        "let regex = #/[[a]]/#",
        "let regex = #/(?x) [a]/#",
        "let regex = #/[a]+/#",
        "let regex = #/[a]suffix?/#",
        "let regex = #/[a][b/#",
        "let regex = #/é[a]/#",
    ])
    func ignoresEntirePatternsContainingUnsupportedSyntax(source: String) {
        #expect(SingleCharacterRegexClassRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func disableCommandSuppressesOnlyTheSpecifiedLine() throws {
        let source = """
        let first = #/pre[a]post/#
        // swiftlint:disable:next single_character_regex_class
        let ignored = #/pre[b]post/#
        let last = #/^[0]$/#
        // swiftlint:disable single_character_regex_class
        let alsoIgnored = #/[c]/#
        // swiftlint:enable single_character_regex_class
        let enabledAgain = #/[d]/#
        """
        let configuration = try #require(makeConfig(nil, SingleCharacterRegexClassRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)

        #expect(result.count == 3)
        #expect(result.compactMap(\.location.line).sorted() == [1, 4, 8])
    }

    @Test(arguments: ["let regex = #/[a]/", "let regex = #/[a]/##"])
    func skipsMalformedDelimiters(source: String) {
        #expect(SingleCharacterRegexClassRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksEachConditionalCompilationBranch() {
        let source = """
        #if FIRST
        let first = #/[a]/#
        #else
        let second = #/[b]/#
        #endif
        """
        let violations = SingleCharacterRegexClassRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [2, 4])
    }
}
