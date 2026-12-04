@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct PossibleRawStringInterpolationRuleTests {
    @Test
    func severityConfigurationIsRespected() throws {
        let file = SwiftLintFile(contents: ##"let value = #"Hello \(name)"#"##)
        let defaultRule = PossibleRawStringInterpolationRule()
        let warningRule = try PossibleRawStringInterpolationRule(configuration: ["severity": "warning"])
        let errorRule = try PossibleRawStringInterpolationRule(configuration: ["severity": "error"])

        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(warningRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: PossibleRawStringInterpolationRule.identifier)) {
            try PossibleRawStringInterpolationRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = ##"""
        let first = #"\(first)"#
        // swiftlint:disable possible_raw_string_interpolation
        let ignored = #"\(ignored)"#
        // swiftlint:enable possible_raw_string_interpolation
        let enabledAgain = #"\(last)"#
        """##
        let configuration = try #require(makeConfig(nil, PossibleRawStringInterpolationRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test
    func keywordsAndAnUnderscoreAreNotIdentifiers() {
        let source = ##"let s = #"\(true) \(if) \(class) \(_) \(value) \(_v2)"#"##
        let violations = PossibleRawStringInterpolationRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 2)
        #expect(violations.map(\.location.line) == [1, 1])
        #expect(violations.map(\.location.character) == [39, 48])
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = ##"let s = #"😀é \(value)"#"##
        let violations = PossibleRawStringInterpolationRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 15)
    }

    @Test
    func skipsAdjacentBackslashesRegardlessOfSequenceLength() {
        let source = ##"let s = #"one \(a) two \\(b) three \\\(c) four \\\\(d)"#"##
        let violations = PossibleRawStringInterpolationRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 1)
        #expect(violations.first?.location.character == 15)
    }

    @Test(arguments: [
        ##"let s = #"Issue #\(number)"#"##,
        ###"let s = ##"#\(number)"##"###,
        ##"let s = #"\#\#\(number)"#"##,
        ###"let s = ##"\##\##\(number)"##"###,
    ])
    func reportsInterpolationLikeTextAfterLiteralHash(source: String) {
        #expect(PossibleRawStringInterpolationRule().validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test(arguments: [
        (##"let s = #"\#(value)"#"##, 0),
        (##"let s = #"\#\(name)"#"##, 0),
        (###"let s = ##"\##\(name)"##"###, 0),
        (###"let s = ##"\##(value)"##"###, 0),
        (###"let s = ##"\#(name) \(other)"##"###, 1),
        (###"let s = ##"\(name)"##"###, 1),
        (#"let s = "ordinary \\(name)""#, 0),
    ])
    func distinguishesDelimiterHashes(source: String, expectedCount: Int) {
        let violations = PossibleRawStringInterpolationRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == expectedCount)
    }

    @Test(arguments: [
        ##"let s = #"Hello \(name)""##,
        ##"let s = #"Hello \(name)"##,
        ###"let s = ##"Hello \(name)"#"###,
    ])
    func skipsMalformedExtendedLiterals(source: String) {
        let violations = PossibleRawStringInterpolationRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.isEmpty)
    }
}
