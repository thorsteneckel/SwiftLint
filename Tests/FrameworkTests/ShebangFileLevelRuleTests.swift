import SwiftLintFramework
import Testing

@Suite
struct ShebangFileLevelRuleTests {
    @Test(arguments: [
        ("#!/usr/bin/env swift\n", 1),
        ("// ordinary file\n", 2),
    ])
    func onlyOptedInRuleReportsOnShebangLine(contents: String, expectedCount: Int) throws {
        let ruleList = RuleList(rules: FileLevelShebangRule.self, OrdinaryShebangRule.self)
        let configuration = try Configuration(dict: [:], ruleList: ruleList)
        let storage = RuleStorage()
        let file = SwiftLintFile(contents: contents)
        let violations = Linter(file: file, configuration: configuration)
            .collect(into: storage).styleViolations(using: storage)
        #expect(violations.count == expectedCount)
        #expect(violations.contains { $0.ruleIdentifier == FileLevelShebangRule.identifier })
        #expect(violations.contains { $0.ruleIdentifier == OrdinaryShebangRule.identifier } == (expectedCount == 2))
    }
}

private struct FileLevelShebangRule: Rule, SourceKitFreeRule, ShebangLineReportingRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_level_shebang_mock",
        name: "File-level shebang mock",
        description: "Test a file-level diagnostic",
        kind: .lint
    )

    func validate(file: SwiftLintFile) -> [StyleViolation] {
        [StyleViolation(ruleDescription: Self.description, location: Location(file: file.path, line: 1, character: 1))]
    }
}

private struct OrdinaryShebangRule: Rule, SourceKitFreeRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "ordinary_shebang_mock",
        name: "Ordinary shebang mock",
        description: "Test a normal diagnostic",
        kind: .lint
    )

    func validate(file: SwiftLintFile) -> [StyleViolation] {
        [StyleViolation(ruleDescription: Self.description, location: Location(file: file.path, line: 1, character: 1))]
    }
}
