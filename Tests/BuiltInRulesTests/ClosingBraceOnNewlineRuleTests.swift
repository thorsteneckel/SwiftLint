@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ClosingBraceOnNewlineRuleTests {
    @Test
    func emptyAndSingleLineOptionsAreIndependent() throws {
        let sources = [
            "func work() { /* note */ }",
            "func work() {\n    /* note */ }",
            "func work() { action() }",
            "func work() {\n    action() }",
        ]
        let cases: [(allowEmpty: Bool, allowSingleLine: Bool, expected: [Bool])] = [
            (true, true, [false, false, false, true]),
            (true, false, [false, false, true, true]),
            (false, true, [false, true, false, true]),
            (false, false, [true, true, true, true]),
        ]
        for testCase in cases {
            let rule = try ClosingBraceOnNewlineRule(configuration: [
                "allow_empty": testCase.allowEmpty,
                "allow_single_line": testCase.allowSingleLine,
            ])
            for (source, expected) in zip(sources, testCase.expected) {
                let violations = rule.validate(file: SwiftLintFile(contents: source))
                #expect(violations.count == (expected ? 1 : 0))
            }
        }
    }

    @Test
    func defaultOptionsAndSeverity() throws {
        let defaultRule = ClosingBraceOnNewlineRule()
        let sameLine = SwiftLintFile(contents: "func work() { action() }")
        let empty = SwiftLintFile(contents: "func work() {\n    /* note */ }")
        let multiline = SwiftLintFile(contents: "func work() {\n    action() }")
        #expect(defaultRule.validate(file: sameLine).isEmpty)
        #expect(defaultRule.validate(file: empty).isEmpty)
        #expect(defaultRule.validate(file: multiline).first?.severity == .warning)

        let warningRule = try ClosingBraceOnNewlineRule(configuration: ["severity": "warning"])
        let errorRule = try ClosingBraceOnNewlineRule(configuration: ["severity": "error"])
        #expect(warningRule.validate(file: multiline).first?.severity == .warning)
        #expect(errorRule.validate(file: multiline).first?.severity == .error)
    }

    @Test
    func commentsBeforeTheBraceAreNotIgnored() throws {
        let rule = ClosingBraceOnNewlineRule()
        let source = """
        func first() {
            action() // explanation
        }
        func second() {
            action()
            /* explanation */ }
        func third() {
            action()
            /* outer
               /* nested */
            */
        }
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 6)
    }

    @Test
    func closingBraceLocationUsesSourceCoordinatesWithCRLF() throws {
        let rule = ClosingBraceOnNewlineRule()
        let source = "func work() {\r\n    action() }"
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 2)
        #expect(violations.first?.location.character == 14)
    }

    @Test
    func closureAndContainingFunctionAreCheckedSeparately() throws {
        let rule = ClosingBraceOnNewlineRule()
        let source = """
        func work() {
            let callback = {
                action() }
            callback() }
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [3, 4])
    }

    @Test(arguments: [
        "func work() {\n    action(",
        "let callback = {\n    action()",
    ])
    func incompleteBodiesAreSkipped(source: String) throws {
        let rule = ClosingBraceOnNewlineRule()
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }
}
