@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct BlankLineBetweenCallArgumentsRuleTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func checksPhysicalLineBreaks(newline: String) {
        let source = ["call(first: 1,", " \t", "  second: 2)"].joined(separator: newline)
        let result = BlankLineBetweenCallArgumentsRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.character == 3)
    }

    @Test
    func reportsEachGapAndNestedCalls() {
        let source = """
        call(first: nested(one: 1,

                           two: 2),

             second: 2,

             third: 3)
        """
        let result = BlankLineBetweenCallArgumentsRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [3, 5, 7])
    }

    @Test(arguments: [
        "call(first: 1, second: 2)",
        "call(\n\nfirst: 1\n\n)",
        "call(first: 1,\n// explanation\n\nsecond: 2)",
        "call(first: 1,\n/* explanation */\n\nsecond: 2)",
        "call(first: {\n\nwork()\n}, second: 2)",
        "call(first: \"\"\"\n\n\n\"\"\", second: 2)",
        "#example(call(first: 1,\n\nsecond: 2))",
        "@Example var x = call(first: 1,\n\nsecond: 2)",
        "call(first: 1,\n\n",
    ])
    func preservesCommentsArgumentsAndExcludedContexts(source: String) {
        #expect(BlankLineBetweenCallArgumentsRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "call(first: 1,\n\nsecond: 2)")
        let errorRule = try BlankLineBetweenCallArgumentsRule(configuration: ["severity": "error"])
        #expect(BlankLineBetweenCallArgumentsRule().validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: BlankLineBetweenCallArgumentsRule.identifier)) {
            try BlankLineBetweenCallArgumentsRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func disablesAndEnablesReporting() throws {
        let source = """
        first(a: 1,

              b: 2)
        // swiftlint:disable blank_line_between_call_arguments
        ignored(a: 1,

                b: 2)
        // swiftlint:enable blank_line_between_call_arguments
        last(a: 1,

             b: 2)
        """
        let config = try #require(makeConfig(nil, BlankLineBetweenCallArgumentsRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [3, 11])
    }
}
