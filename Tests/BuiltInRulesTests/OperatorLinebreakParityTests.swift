@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct OperatorLinebreakParityTests {
    @Test(arguments: ["\n", "\r\n"])
    func reportsUnicodePositionAndRespectsNextDirective(newline: String) throws {
        let prefix = "let emoji = \"😀\"; let value "
        let source = [
            "// header",
            prefix + "= item",
            "// swiftlint:disable:next operator_linebreak",
            "let skipped = item",
            "let other = item",
        ].joined(separator: newline)
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let options = ["long_assignment_line_length": 12]
        let rule = try OperatorLinebreakRule(configuration: options)
        let raw = rule.validate(file: file)
        #expect(raw.count == 3)
        #expect(raw.compactMap(\.location.line).sorted() == [2, 4, 5])
        #expect(raw.first(where: { $0.location.line == 2 })?.location.character == prefix.utf16.count + 1)
        let config = try #require(makeConfig(options, OperatorLinebreakRule.identifier))
        let result = violations(Example(code: source), config: config)
        #expect(result.map(\.ruleIdentifier) == ["operator_linebreak", "operator_linebreak"])
        #expect(result.compactMap(\.location.line).sorted() == [2, 5])
    }
}
