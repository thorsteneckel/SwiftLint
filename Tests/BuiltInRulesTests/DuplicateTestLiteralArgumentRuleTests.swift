@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DuplicateTestLiteralArgumentRuleTests {
    @Test
    func reportsEachLaterSpellingAndResetsForEachAttribute() {
        let source = """
        @Test(arguments: [1, 2, 1, 1]) func first(_ n: Int) {}
        @Test(arguments: [1, 2]) func second(_ n: Int) {}
        @Testing.Test(arguments: [false, false]) func third(_ b: Bool) {}
        """
        let result = DuplicateTestLiteralArgumentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [1, 1, 3])
    }

    @Test(arguments: [
        "@Test(arguments: [-1, -1]) func f(_ n: Int) {}",
        "@Test(arguments: [(1, 1), (1, 1)]) func f(_ n: (Int, Int)) {}",
        "@Test(arguments: [1, 1], arguments: [2, 2]) func f(_ a: Int, _ b: Int) {}",
        "@Test(arguments: zip([1, 1], [2, 2])) func f(_ a: Int, _ b: Int) {}",
        "@Other.Test(arguments: [1, 1]) func f(_ n: Int) {}",
        "@Test(arguments: [1, 1]) var value: Int",
        "@Test(arguments: [1, 1] func f(_ n: Int) {}",
    ])
    func skipsUnsupportedAndMalformedForms(source: String) {
        #expect(DuplicateTestLiteralArgumentRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsDuplicatesInEachCartesianSourceIndependently() {
        let source = "@Test(arguments: [1, 1], [2, 2, 2]) func f(_ a: Int, _ b: Int) {}"
        let result = DuplicateTestLiteralArgumentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 3)
        #expect(result.map(\.reason) == [
            "Repeated literal spelling in test argument source 1",
            "Repeated literal spelling in test argument source 2",
            "Repeated literal spelling in test argument source 2",
        ])
        #expect(result.map(\.location.character) == [22, 30, 33])
    }

    @Test(arguments: [
        "@Test(arguments: [1, 1], [2]) func f(_ a: Int, _ b: Int) {}",
        "@Test(arguments: [1], [2, 2]) func f(_ a: Int, _ b: Int) {}",
        "@Test(.enabled(if: true), arguments: [1, 1], [value]) func f(_ a: Int, _ b: Int) {}",
    ])
    func reportsDuplicateInOnlyOneSource(source: String) {
        #expect(DuplicateTestLiteralArgumentRule().validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test(arguments: [
        "@Test(arguments: [1, 1], []) func f(_ a: Int, _ b: Int) {}",
        "@Test(arguments: [], [2, 2]) func f(_ a: Int, _ b: Int) {}",
        "@Test(arguments: [1, 1], [repeat each values]) func f(_ a: Int, _ b: Int) {}",
        "@Test(arguments: [repeat each values], [2, 2]) func f(_ a: Int, _ b: Int) {}",
        "@Test(arguments: [1, 1], values) func f(_ a: Int, _ b: Int) {}",
        "@Test(arguments: values, [2, 2]) func f(_ a: Int, _ b: Int) {}",
        "@Test(arguments: [1, 1], [2, 2], [3, 3]) func f(_ a: Int, _ b: Int, _ c: Int) {}",
        "@Test(arguments: [1, 2], [1, 2]) func f(_ a: Int, _ b: Int) {}",
    ])
    func skipsEmptyUncertainAndDifferentSources(source: String) {
        #expect(DuplicateTestLiteralArgumentRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsCartesianPositionsAfterUnicodeAndCRLF() {
        let source = "// header\r\n@Test(arguments: [\"😀\", \"😀\"], [1, 1]) func f(_ a: String, _ b: Int) {}"
        let result = DuplicateTestLiteralArgumentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.map(\.location.line) == [2, 2])
        #expect(result.map(\.location.character) == [25, 36])
    }

    @Test
    func cartesianSeverityAndDisableCommands() throws {
        let rule = try DuplicateTestLiteralArgumentRule(configuration: ["severity": "error"])
        let source = "@Test(arguments: [1, 1], [2]) func f(_ a: Int, _ b: Int) {}"
        #expect(rule.validate(file: SwiftLintFile(contents: source)).first?.severity == .error)
        let disabled = "// swiftlint:disable:next duplicate_test_literal_argument\n" + source
        let config = try #require(makeConfig(nil, DuplicateTestLiteralArgumentRule.identifier,
                                             skipDisableCommandTests: true))
        #expect(violations(Example(code: disabled), config: config).isEmpty)
    }

    @Test
    func comparesExactUTF8SpellingWithoutNormalizing() {
        let composed = "\u{00E9}"
        let decomposed = "e\u{0301}"
        let source = "@Test(arguments: [\"\(composed)\", \"\(decomposed)\", \"\(composed)\"]) func f(_ s: String) {}"
        let result = DuplicateTestLiteralArgumentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
    }

    @Test
    func doesNotCompareInterpolatedStrings() {
        let source = #"@Test(arguments: ["\(value)", "\(value)"]) func f(_ s: String) {}"#
        #expect(DuplicateTestLiteralArgumentRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func keepsAlternativeSpellingDistinct() {
        let source = ##"@Test(arguments: ["a", #"a"#, "a", 1, 01, 1]) func f(_ s: String) {}"##
        let result = DuplicateTestLiteralArgumentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func checksVisibleConditionalBranches(lineBreak: String) {
        let source = [
            "#if FIRST",
            "@Test(arguments: [1, 1]) func first(_ n: Int) {}",
            "#else",
            "@Test(arguments: [2, 2]) func second(_ n: Int) {}",
            "#endif",
        ].joined(separator: lineBreak)
        let result = DuplicateTestLiteralArgumentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        if lineBreak == "\n" {
            #expect(result.map(\.location.line) == [2, 4])
        }
    }

    @Test
    func appliesSeverityConfiguration() throws {
        let rule = try DuplicateTestLiteralArgumentRule(configuration: ["severity": "error"])
        let result = rule.validate(file: SwiftLintFile(contents: "@Test(arguments: [1, 1]) func f(_ n: Int) {}"))
        #expect(result.first?.severity == .error)
    }

    @Test
    func disableCommandsControlLintResults() throws {
        let source = """
        @Test(arguments: [1, 1]) func first(_ n: Int) {}
        // swiftlint:disable duplicate_test_literal_argument
        @Test(arguments: [1, 1]) func second(_ n: Int) {}
        // swiftlint:enable duplicate_test_literal_argument
        @Test(arguments: [1, 1]) func third(_ n: Int) {}
        """
        let config = try #require(makeConfig(nil, DuplicateTestLiteralArgumentRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
