import SwiftLintFramework
import Testing

@Suite
struct UnicodeCommandLocationTests {
    @Test(arguments: [
        ("// swiftlint:disable rule_id", 4, 29),
        ("// swiftlint:disable rule_id - 😀", 4, 34),
        ("// 😀 swiftlint:disable rule_id", 7, 32),
        ("// e\u{0301} swiftlint:disable rule_id - 😀", 7, 37),
        ("let text = \"😀\" // swiftlint:disable rule_id - é", 20, 49),
        ("// 😀 swiftlint:disable rule_id - 😀\r\n", 7, 37),
    ])
    func commandRangeUsesUTF16Columns(contents: String, start: Int, end: Int) throws {
        let commands = SwiftLintFile(contents: contents).commands()
        #expect(commands.count == 1)
        let command = try #require(commands.first)
        #expect(command.line == 1)
        #expect(command.range == start..<end)
    }

    @Test
    func disableRegionIncludesEOFWithUnicodeExplanation() {
        let file = SwiftLintFile(contents: "// 😀 swiftlint:disable rule_id - 😀")
        let eof = Location(file: file.path, line: 1, character: 37)
        let disabled = file.regions().contains {
            $0.contains(eof) && $0.disabledRuleIdentifiers.contains("rule_id")
        }
        #expect(disabled)
    }

    @Test
    func linterRespectsUnicodeDisableAtEOF() throws {
        let configuration = try Configuration(dict: [:], ruleList: RuleList(rules: UnicodeEOFRule.self))
        func violations(in contents: String) -> [StyleViolation] {
            let file = SwiftLintFile(contents: contents)
            let storage = RuleStorage()
            return Linter(file: file, configuration: configuration)
                .collect(into: storage).styleViolations(using: storage)
        }
        #expect(violations(in: "// 😀 no command").count == 1)
        #expect(violations(in: "// 😀 swiftlint:disable unicode_eof_mock - 😀").isEmpty)
    }

    @Test(arguments: [
        ("// 😀 swiftlint:disable:next rule_id - 😀\r\nlet value = 0\r\n", 2, 1),
        ("let value = 0\r\n// 😀 swiftlint:disable:previous rule_id - 😀\r\n", 1, 2),
        ("let text = \"😀\" // swiftlint:disable:this rule_id - 😀\r\n", 1, 2),
    ])
    func lineModifiersPreserveScope(contents: String, disabledLine: Int, enabledLine: Int) {
        let file = SwiftLintFile(contents: contents)
        func isDisabled(on line: Int) -> Bool {
            let location = Location(file: file.path, line: line, character: 1)
            return file.regions().contains {
                $0.contains(location) && $0.disabledRuleIdentifiers.contains("rule_id")
            }
        }
        #expect(isDisabled(on: disabledLine))
        #expect(!isDisabled(on: enabledLine))
    }
}

private struct UnicodeEOFRule: Rule, SourceKitFreeRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "unicode_eof_mock",
        name: "Unicode EOF mock",
        description: "Test a diagnostic at the end of a file",
        kind: .lint
    )

    func validate(file: SwiftLintFile) -> [StyleViolation] {
        let location = Location(file: file.path, line: 1, character: file.contents.utf16.count + 1)
        return [StyleViolation(ruleDescription: Self.description, location: location)]
    }
}
