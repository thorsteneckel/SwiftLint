@testable import SwiftLintBuiltInRules
import SwiftLintCore
@testable import SwiftLintFramework
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct VoidReturnLineEndingTests {
    private func lintAndCorrect(_ source: String) -> ([StyleViolation], String, Int) {
        let rule = ReturnValueFromVoidFunctionRule()
        let identifier = ReturnValueFromVoidFunctionRule.identifier
        let configuration = Configuration(
            rulesMode: .onlyConfiguration([identifier]),
            allRulesWrapped: [(rule, false)]
        )
        let file = SwiftLintFile(contents: source)
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: configuration).collect(into: storage)
        let violations = linter.styleViolations(using: storage)
        let corrections = linter.correct(using: storage)
        return (violations, file.contents, corrections[identifier] ?? 0)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func preservesUniformLineEndings(newline: String) {
        let source = ["func f() {", "    return print(\"value\")", "}"].joined(separator: newline)
        let expected = ["func f() {", "    print(\"value\")", "    return", "}"].joined(separator: newline)
        let (violations, result, count) = lintAndCorrect(source)
        #expect(violations.count == 1)
        #expect(count == 1)
        #expect(result == expected)

        let (remainingViolations, resultAgain, secondCount) = lintAndCorrect(result)
        #expect(remainingViolations.isEmpty)
        #expect(secondCount == 0)
        #expect(resultAgain == expected)
    }

    @Test(arguments: ["\n", "\r\n"])
    func preservesDisabledReturnAndCorrectsEnabledReturnWithSameLineEndings(newline: String) {
        let source = [
            "// swiftlint:disable return_value_from_void_function",
            "func disabled() {",
            "    return print(\"disabled\")",
            "}",
            "// swiftlint:enable return_value_from_void_function",
            "func enabled() {",
            "    return print(\"enabled\")",
            "}",
        ].joined(separator: newline)
        let expected = [
            "// swiftlint:disable return_value_from_void_function",
            "func disabled() {",
            "    return print(\"disabled\")",
            "}",
            "// swiftlint:enable return_value_from_void_function",
            "func enabled() {",
            "    print(\"enabled\")",
            "    return",
            "}",
        ].joined(separator: newline)
        let (_, result, count) = lintAndCorrect(source)
        #expect(count == 1)
        #expect(result == expected)
        let (_, resultAgain, secondCount) = lintAndCorrect(result)
        #expect(secondCount == 0)
        #expect(resultAgain == expected)
    }

    @Test(arguments: [
        "func f() {\r\n    return print(\"value\")\n}",
        "func f() {\r    return print(\"value\")\r\n}",
        "func f() {\n    /* text\r\n       more */ return print(\"value\")\n}",
    ])
    func diagnosesButDoesNotCorrectMixedLineEndings(source: String) {
        let (violations, result, count) = lintAndCorrect(source)
        #expect(violations.count == 1)
        #expect(count == 0)
        #expect(result == source)

        let (remainingViolations, resultAgain, secondCount) = lintAndCorrect(result)
        #expect(remainingViolations.count == 1)
        #expect(secondCount == 0)
        #expect(resultAgain == source)
    }

    @Test
    func usesLFWhenSourceHasNoLineEnding() {
        let source = "func f(){return print(\"value\")}"
        let expected = "func f(){print(\"value\")\nreturn}"
        let (violations, result, count) = lintAndCorrect(source)
        #expect(violations.count == 1)
        #expect(count == 1)
        #expect(result == expected)

        let (remainingViolations, resultAgain, secondCount) = lintAndCorrect(result)
        #expect(remainingViolations.isEmpty)
        #expect(secondCount == 0)
        #expect(resultAgain == expected)
    }
}
