@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ConstantBooleanConditionParityTests {
    @Test(arguments: ["\n", "\r\n"])
    func reportsUnicodePositionAndRespectsNextDirective(newline: String) throws {
        let prefix = "let emoji = \"😀\"; "
        let source = [
            "// header",
            prefix + "while false {}",
            "// swiftlint:disable:next constant_boolean_condition",
            "while false {}",
            "while false {}",
        ].joined(separator: newline)
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let options = ["checks_while_false": true]
        let rule = try ConstantBooleanConditionRule(configuration: options)
        let raw = rule.validate(file: file)
        #expect(raw.count == 3)
        #expect(raw.compactMap(\.location.line).sorted() == [2, 4, 5])
        #expect(raw.first(where: { $0.location.line == 2 })?.location.character == prefix.utf16.count + 7)
        let config = try #require(makeConfig(options, ConstantBooleanConditionRule.identifier))
        let result = violations(Example(code: source), config: config)
        #expect(result.map(\.ruleIdentifier) == ["constant_boolean_condition", "constant_boolean_condition"])
        #expect(result.compactMap(\.location.line).sorted() == [2, 5])
    }
}
