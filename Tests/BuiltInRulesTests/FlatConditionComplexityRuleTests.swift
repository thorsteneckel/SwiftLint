@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FlatConditionComplexityRuleTests {
    @Test
    func defaultLimitAndConfiguredSeverities() throws {
        let defaultRule = FlatConditionComplexityRule()
        #expect(defaultRule.validate(file: SwiftLintFile(contents: "if a && b && c {}")).isEmpty)
        let warning = defaultRule.validate(file: SwiftLintFile(contents: "if a && b && c && d {}"))
        #expect(warning.count == 1)
        #expect(warning.first?.severity == .warning)
        let configured = try FlatConditionComplexityRule(configuration: ["warning": 2, "error": 3])
        #expect(configured.validate(file: SwiftLintFile(contents: "if a && b && c {}"))
            .first?.severity == .warning)
        let error = configured.validate(file: SwiftLintFile(contents: "if a && b && c && d {}"))
        #expect(error.first?.severity == .error)
        #expect(error.first?.reason.contains("4 flat terms") == true)
    }

    @Test
    func countsConditionElementsAndTopLevelConnectors() throws {
        let rule = try FlatConditionComplexityRule(configuration: ["warning": 2])
        let source = "if let item = value, item.isReady && enabled, #available(macOS 14, *) {}"
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.reason.contains("4 flat terms") == true)
        #expect(result.first?.location.character == 1)
    }

    @Test(arguments: [
        "if (a && b && c) && d {}",
        "if check(a && b && c) && d {}",
        "if a == b && c >= d {}",
        "if let item = make(a && b && c), item.isReady {}",
        "if #example(a && b && c) && d {}",
        "#if A && B && C\nlet value = 1\n#endif",
        "#example({ if a && b && c {} })",
        "@Feature({ if a && b && c {} }) func f() {}",
        "repeat {} while a && b && c",
    ])
    func respectsFlatAndExcludedScopes(source: String) throws {
        let rule = try FlatConditionComplexityRule(configuration: ["warning": 2])
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: [
        "@MainActor func f() { if a && b && c {} }",
        "@MainActor struct S { func f() { if a && b && c {} } }",
        "@Test func f() { guard a && b && c else { return } }",
        "let f = { @MainActor in if a && b && c {} }",
        "@Feature func f() { while a && b && c {} }",
    ])
    func checksWrittenConditionsInAttributedBodies(source: String) throws {
        let rule = try FlatConditionComplexityRule(configuration: ["warning": 2])
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = rule.validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.severity == .warning)
        #expect(result.first?.reason.contains("3 flat terms") == true)
    }

    @Test
    func checksAttributedClosureIndependentlyOfEnclosingCondition() throws {
        let rule = try FlatConditionComplexityRule(configuration: ["warning": 2])
        let source = "func f() { if a && b && c { let action = { @MainActor in if d && e && f {} } } }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).count == 2)
    }

    @Test
    func checksConditionalBranchesInAttributedType() throws {
        let rule = try FlatConditionComplexityRule(configuration: ["warning": 2])
        let source = """
        @MainActor struct S {
            func f() {
                #if FIRST
                if a && b && c {}
                #else
                guard d && e && f else { return }
                #endif
            }
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = rule.validate(file: file)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [4, 6])
    }

    @Test
    func checksIndependentIfGuardWhileAndCompilationBranches() throws {
        let rule = try FlatConditionComplexityRule(configuration: ["warning": 2])
        let source = """
        #if FIRST
        if a && b && c {} else if d && e && f {}
        #else
        guard g, h, i else { return }
        while j || k || l {}
        #endif
        """
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line).sorted { ($0 ?? 0) < ($1 ?? 0) } == [2, 2, 4, 5])
        #expect(result.count == 4)
    }

    @Test
    func reportsKeywordPositionsAfterUnicodeAndCRLF() throws {
        let rule = try FlatConditionComplexityRule(configuration: ["warning": 2])
        let source = "let s = \"😀\"; if a && b && c {}\r\nwhile d && e && f {}"
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.map(\.location.line) == [1, 2])
        #expect(result.compactMap(\.location.character).sorted() == [1, 15])
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        @MainActor func first() { if a && b && c {} }
        // swiftlint:disable flat_condition_complexity
        @MainActor func disabled() { if d && e && f {} }
        // swiftlint:enable flat_condition_complexity
        @MainActor func last() { while g && h && i {} }
        """
        let config = try #require(makeConfig(["warning": 2], FlatConditionComplexityRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test
    func rejectsInvalidConfiguration() {
        #expect(throws: Issue.invalidConfiguration(ruleID: FlatConditionComplexityRule.identifier)) {
            try FlatConditionComplexityRule(configuration: ["warning": "invalid"])
        }
    }
}
