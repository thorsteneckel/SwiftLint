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
}
