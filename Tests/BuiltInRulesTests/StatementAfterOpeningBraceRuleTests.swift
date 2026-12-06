@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct StatementAfterOpeningBraceRuleTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func permitsOnlySingleItemCompactFunctionsAndInitializers(newline: String) throws {
        let source = [
            "func compact() { work() }",
            "class S { init() { work() }; deinit { work() } }",
            "func multiple() { work(); finish() }",
            "func multiline() { work()",
            "}",
            "var value: Int { get { 1 } }",
        ].joined(separator: newline)
        let file = SwiftLintFile(contents: source)
        let rule = try StatementAfterOpeningBraceRule(configuration: ["allow_compact_functions": true])
        #expect(rule.validate(file: file).compactMap(\.location.line).sorted() == [2, 3, 4, 6])
        #expect(StatementAfterOpeningBraceRule().validate(file: file).compactMap(\.location.line).sorted() ==
            [1, 2, 2, 3, 4, 6])
    }
}
