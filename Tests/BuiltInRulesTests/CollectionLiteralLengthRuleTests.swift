import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct CollectionLiteralLengthRuleTests {
    @Test
    func arrayThresholdsUseConfiguredSeverities() throws {
        let rule = try CollectionLiteralLengthRule(configuration: ["warning": 2, "error": 3])
        let cases: [(String, ViolationSeverity?)] = [
            ("let values = [1, 2]", nil),
            ("let values = [1, 2, 3]", .warning),
            ("let values = [1, 2, 3, 4]", .error),
        ]
        for (contents, expected) in cases {
            let violations = rule.validate(file: SwiftLintFile(contents: contents))
            #expect(violations.count == (expected == nil ? 0 : 1))
            #expect(violations.first?.severity == expected)
        }
    }

    @Test
    func dictionaryPairsUseTheSameThresholds() throws {
        let rule = try CollectionLiteralLengthRule(configuration: ["warning": 2, "error": 3])
        let cases: [(String, ViolationSeverity?)] = [
            ("let values = [1: 1, 2: 2]", nil),
            ("let values = [1: 1, 2: 2, 3: 3]", .warning),
            ("let values = [1: 1, 2: 2, 3: 3, 4: 4]", .error),
        ]
        for (contents, expected) in cases {
            let violations = rule.validate(file: SwiftLintFile(contents: contents))
            #expect(violations.count == (expected == nil ? 0 : 1))
            #expect(violations.first?.severity == expected)
        }
    }

    @Test
    func arrayConfigurationCanOmitErrorThreshold() throws {
        let rule = try CollectionLiteralLengthRule(configuration: [2])
        #expect(rule.configuration.error == nil)
        let file = SwiftLintFile(contents: "let values = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, " +
                                           "11, 12, 13, 14, 15, 16, 17, 18, 19, 20]")
        let violations = rule.validate(file: file)
        #expect(violations.count == 1)
        #expect(violations.first?.severity == .warning)
    }
}
