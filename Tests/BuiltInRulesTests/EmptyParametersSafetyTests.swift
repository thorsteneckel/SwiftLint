import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
@testable import SwiftLintFramework
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct EmptyParametersSafetyTests {
    private func lintAndCorrect(_ source: String) -> ([StyleViolation], String, Int) {
        let rule = EmptyParametersRule()
        let configuration = Configuration(
            rulesMode: .onlyConfiguration([EmptyParametersRule.identifier]),
            allRulesWrapped: [(rule, false)]
        )
        let file = SwiftLintFile(contents: source)
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: configuration).collect(into: storage)
        let violations = linter.styleViolations(using: storage)
        let corrections = linter.correct(using: storage)
        return (violations, file.contents, corrections[EmptyParametersRule.identifier] ?? 0)
    }

    @Test
    func preservesUsedSingleArgumentFunctionAndCall() {
        let source = """
        let callback: (Void) -> Int = { _ in 7 }
        let result = callback(())
        """
        let (violations, contents, count) = lintAndCorrect(source)
        #expect(violations.isEmpty)
        #expect(count == 0)
        #expect(contents == source)
    }

    @Test(arguments: [
        "struct Void {}\nlet callback: (Void) -> Int = { _ in 7 }\nlet result = callback(Void())",
        "typealias Callback = (Void) -> (Void) -> Int",
        "typealias Callback = (/* keep */ Void) -> Int",
        "typealias Callback = (_: Void) -> Int",
        "let callback: () -> Int = { 7 }",
    ])
    func leavesOtherFunctionTypesUntouched(source: String) {
        let (violations, contents, count) = lintAndCorrect(source)
        #expect(violations.isEmpty)
        #expect(count == 0)
        #expect(contents == source)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func preservesDirectivesAndUnicode(newline: String) {
        let source = [
            "let emoji = \"😀\"; let first: (Void) -> Int = { _ in 1 }",
            "// swiftlint:disable empty_parameters",
            "let disabled: (Void) -> Int = { _ in 2 }",
            "// swiftlint:enable empty_parameters",
            "let enabled: (Void) -> Int = { _ in 3 }",
            "// swiftlint:disable:next empty_parameters",
            "let next: (Void) -> Int = { _ in 4 }",
            "let current: (Void) -> Int = { _ in 5 } // swiftlint:disable:this empty_parameters",
            "let previous: (Void) -> Int = { _ in 6 }",
            "// swiftlint:disable:previous empty_parameters",
        ].joined(separator: newline)
        let (violations, contents, count) = lintAndCorrect(source)
        #expect(violations.isEmpty)
        #expect(count == 0)
        #expect(contents == source)
    }

    @Test
    func staysConfigurableButIsNotCorrectable() throws {
        let rule = try EmptyParametersRule(configuration: ["severity": "error"])
        let erasedRule: any Rule = rule
        #expect(!(erasedRule is any CorrectableRule))
        #expect(throws: Issue.invalidConfiguration(ruleID: EmptyParametersRule.identifier)) {
            try EmptyParametersRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func reportsSuperfluousDisableForPausedRule() throws {
        let source = """
        // swiftlint:disable:next empty_parameters
        let callback: (Void) -> Int = { _ in 7 }
        let result = callback(())
        """
        let config = try #require(makeConfig(nil, EmptyParametersRule.identifier))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 1)
        #expect(result.first?.ruleIdentifier == "superfluous_disable_command")
        #expect(result.first?.reason.contains(EmptyParametersRule.identifier) == true)
    }

    @Test
    func anotherRuleCorrectsWhileSingleArgumentFunctionIsPreserved() {
        let source = """
        let callback: (Void) -> Int = { _ in 7 }
        let result = callback(())
        func value()->Int { 0 }
        """
        let expected = """
        let callback: (Void) -> Int = { _ in 7 }
        let result = callback(())
        func value() -> Int { 0 }
        """
        let configuration = Configuration(
            rulesMode: .onlyConfiguration([EmptyParametersRule.identifier, ReturnArrowWhitespaceRule.identifier]),
            allRulesWrapped: [(EmptyParametersRule(), false), (ReturnArrowWhitespaceRule(), false)]
        )
        let file = SwiftLintFile(contents: source)
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: configuration).collect(into: storage)
        let findings = linter.styleViolations(using: storage)
        #expect(findings.count == 1)
        #expect(findings.first?.ruleIdentifier == ReturnArrowWhitespaceRule.identifier)
        let corrections = linter.correct(using: storage)
        #expect(corrections == [ReturnArrowWhitespaceRule.identifier: 1])
        #expect(file.contents == expected)
    }
}
