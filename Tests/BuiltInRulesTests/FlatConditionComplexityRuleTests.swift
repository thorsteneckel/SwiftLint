@testable import SwiftLintBuiltInRules
import SwiftLintCore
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
        "@MainActor func f() { if a && b && c {} }",
        "let f = { @MainActor in if a && b && c {} }",
        "repeat {} while a && b && c",
    ])
    func respectsFlatAndExcludedScopes(source: String) throws {
        let rule = try FlatConditionComplexityRule(configuration: ["warning": 2])
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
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
        if a && b && c {}
        // swiftlint:disable flat_condition_complexity
        if d && e && f {}
        // swiftlint:enable flat_condition_complexity
        while g && h && i {}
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
