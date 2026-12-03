@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct PreferModuleImportRuleTests {
    @Test
    func configurationAndSeverityAreRespected() throws {
        let file = SwiftLintFile(contents: "import struct Foundation.Date")
        let defaultRule = PreferModuleImportRule()
        let warningRule = try PreferModuleImportRule(configuration: ["modules": ["Foundation"]])
        let errorRule = try PreferModuleImportRule(configuration: [
            "modules": ["Foundation"],
            "severity": "error",
        ])

        #expect(defaultRule.validate(file: file).isEmpty)
        #expect(warningRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func acceptsSingleModuleStringAndEmptyList() throws {
        let file = SwiftLintFile(contents: "import struct Foundation.Date")
        let singleModuleRule = try PreferModuleImportRule(configuration: ["modules": "Foundation"])
        let emptyModulesRule = try PreferModuleImportRule(configuration: ["modules": [] as [String]])

        #expect(singleModuleRule.validate(file: file).count == 1)
        #expect(emptyModulesRule.validate(file: file).isEmpty)
    }

    @Test
    func invalidConfigurationIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: PreferModuleImportRule.identifier)) {
            try PreferModuleImportRule(configuration: ["modules": true])
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: PreferModuleImportRule.identifier)) {
            try PreferModuleImportRule(configuration: ["modules": ["Foundation", 17] as [Any]])
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: PreferModuleImportRule.identifier)) {
            try PreferModuleImportRule(configuration: ["severity": "invalid"])
        }
    }

    @Test(arguments: [
        ("import Foundation", 0),
        ("import Foundation.NSDate", 0),
        ("import struct Foundation.Date", 1),
        ("import func Foundation.NSLog", 1),
        ("import let Foundation.value", 1),
        ("import struct Foundation.Sub.Value", 1),
        ("import struct FoundationExtra.Date", 0),
        ("@testable import struct Foundation.Date", 1),
        ("public import struct Foundation.Date", 1),
        ("import struct Foundation", 0),
        ("import func Foundation.", 0),
    ])
    func configuredRootMatchesOnlyExplicitSelectiveImports(source: String, expectedCount: Int) throws {
        let rule = try PreferModuleImportRule(configuration: ["modules": ["Foundation"]])
        #expect(rule.validate(file: SwiftLintFile(contents: source)).count == expectedCount)
    }

    @Test
    func ignoresBackticksOnConfiguredAndSourceNames() throws {
        let rule = try PreferModuleImportRule(configuration: ["modules": ["`class`"]])
        let violations = rule.validate(file: SwiftLintFile(contents: "import struct `class`.Item"))
        #expect(violations.count == 1)
    }

    @Test
    func comparesUnicodeModuleSpellingAsUTF8() throws {
        let rule = try PreferModuleImportRule(configuration: ["modules": ["Café"]])
        let source = "import struct Café.Value\nimport struct Cafe\u{301}.Value"
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
    }

    @Test
    func checksEachSyntacticConditionalCompilationBranch() throws {
        let rule = try PreferModuleImportRule(configuration: ["modules": ["Foundation"]])
        let source = "#if DEBUG\nimport struct Foundation.Date\n#else\nimport func Foundation.NSLog\n#endif"
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 2)
        #expect(violations.map(\.location.line) == [2, 4])
        #expect(violations.map(\.location.character) == [1, 1])
    }

    @Test
    func disableAndEnableCommandsControlConfiguredRule() throws {
        let source = """
        import struct Foundation.Date
        // swiftlint:disable prefer_module_import
        import class Foundation.NSObject
        // swiftlint:enable prefer_module_import
        import func Foundation.NSLog
        """
        let configuration = try #require(makeConfig(["modules": ["Foundation"]], PreferModuleImportRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test
    func reportsImportKeywordAtUTF16Column() throws {
        let rule = try PreferModuleImportRule(configuration: ["modules": ["Foundation"]])
        let source = "/* 😀 */ import struct Foundation.Date"
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 10)
    }
}
