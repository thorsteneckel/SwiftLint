@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct BinaryOperatorParameterNamesRuleTests {
    @Test
    func reportsLocalParameterNamesInSourceOrder() {
        let source = "func + (_ left: A, _ right: B) -> A { left }"
        let result = BinaryOperatorParameterNamesRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.character) == [11, 22])
    }

    @Test
    func skipsUnusedAndEscapedConventionalNames() {
        let source = "func + (_: A, `rhs`: B) -> A { fatalError() }"
        #expect(BinaryOperatorParameterNamesRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func excludesConfiguredOperators() throws {
        let source = "func => (key: A, value: A) -> A { key }"
        let file = SwiftLintFile(contents: source)
        let rule = try BinaryOperatorParameterNamesRule(configuration: ["excluded_operators": ["=>"]])
        #expect(rule.validate(file: file).isEmpty)
        #expect(BinaryOperatorParameterNamesRule().validate(file: file).count == 2)
    }

    @Test
    func checksOnlyBinaryDefinitions() {
        let source = """
        func add(left: A, right: A) -> A { left }
        prefix func ! (value: A) -> A { value }
        protocol P { static func + (left: Self, right: Self) -> Self }
        @Example func + (left: A, right: A) -> A { left }
        struct A { static func == (left: A, right: A) -> Bool { true } }
        """
        let result = BinaryOperatorParameterNamesRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [5, 5])
    }

    @Test
    func reportsUTF16Column() {
        let source = "let emoji = \"😀\"; func + (left: A, rhs: A) -> A { left }"
        let result = BinaryOperatorParameterNamesRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.character == 27)
    }

    @Test
    func severityAndInvalidConfiguration() throws {
        let file = SwiftLintFile(contents: "func + (left: A, rhs: A) -> A { left }")
        let errorRule = try BinaryOperatorParameterNamesRule(configuration: ["severity": "error"])
        #expect(BinaryOperatorParameterNamesRule().validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: BinaryOperatorParameterNamesRule.identifier)) {
            try BinaryOperatorParameterNamesRule(configuration: ["excluded_operators": true])
        }
    }

    @Test
    func disablesAndEnablesReporting() throws {
        let source = """
        func + (first: A, rhs: A) -> A { first }
        // swiftlint:disable binary_operator_parameter_names
        func - (ignored: A, rhs: A) -> A { ignored }
        // swiftlint:enable binary_operator_parameter_names
        func * (last: A, rhs: A) -> A { last }
        """
        let config = try #require(makeConfig(nil, BinaryOperatorParameterNamesRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
