import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
@testable import SwiftLintFramework
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct EmptySourceFileRuleTests {
    private func lint(_ contents: String, configuration: [String: Any] = [:]) throws -> [StyleViolation] {
        let rule = try EmptySourceFileRule(configuration: configuration)
        let config = Configuration(
            rulesMode: .onlyConfiguration([EmptySourceFileRule.identifier]),
            allRulesWrapped: [(rule, false)]
        )
        let file = SwiftLintFile(contents: contents)
        let storage = RuleStorage()
        return Linter(file: file, configuration: config).collect(into: storage).styleViolations(using: storage)
    }

    @Test(arguments: [
        ("", 1, 1),
        ("\n", 2, 1),
        (" \t\r\n", 2, 1),
    ])
    func emptyFilesAreReportedByLinter(contents: String, line: Int, column: Int) throws {
        let violations = try lint(contents)
        #expect(violations.count == 1)
        #expect(violations.first?.ruleIdentifier == EmptySourceFileRule.identifier)
        #expect(violations.first?.location.line == line)
        #expect(violations.first?.location.character == column)
    }

    @Test(arguments: [
        ("#!/usr/bin/env swift", 1, 21),
        ("#!/usr/bin/env swift\n", 2, 1),
    ])
    func shebangOnlyHonorsDirectiveConfiguration(contents: String, line: Int, column: Int) throws {
        #expect(try lint(contents).isEmpty)
        let strict = try lint(contents, configuration: ["allow_directive_only": false])
        #expect(strict.count == 1)
        #expect(strict.first?.ruleIdentifier == EmptySourceFileRule.identifier)
        #expect(strict.first?.location.line == line)
        #expect(strict.first?.location.character == column)
    }

    @Test
    func commentsAndConditionalDirectivesHonorConfiguration() throws {
        #expect(try lint("// marker").isEmpty)
        #expect(try lint("// marker", configuration: ["allow_comment_only": false]).count == 1)
        #expect(try lint("#if DEBUG\n#endif").isEmpty)
        #expect(try lint("#if DEBUG\n#endif", configuration: ["allow_directive_only": false]).count == 1)
        #expect(try lint("#if DEBUG\nstruct DebugOnly {}\n#endif", configuration: [
            "allow_directive_only": false,
        ]).isEmpty)
    }

    @Test
    func severityConfigurationIsRespected() throws {
        #expect(try lint("", configuration: ["severity": "warning"]).first?.severity == .warning)
        #expect(try lint("", configuration: ["severity": "error"]).first?.severity == .error)
    }

    @Test(arguments: [
        ("", ""),
        ("", "\n"),
        ("#!/usr/bin/env swift\n", ""),
        ("#!/usr/bin/env swift\n", "\n"),
    ])
    func fileWideDisableIsRespected(prefix: String, suffix: String) throws {
        let contents = prefix + "// swiftlint:disable empty_source_file" + suffix
        let strict = ["allow_comment_only": false, "allow_directive_only": false]
        let rule = try EmptySourceFileRule(configuration: strict)
        #expect(rule.validate(file: SwiftLintFile(contents: contents)).count == 1)
        #expect(try lint(contents, configuration: strict).isEmpty)
    }

    @Test(arguments: ["", "#!/usr/bin/env swift\n"])
    func fileWideDisableWithUnicodeReasonAndNoFinalNewlineIsRespected(prefix: String) throws {
        let contents = prefix + "// swiftlint:disable empty_source_file - 😀"
        let strict = ["allow_comment_only": false, "allow_directive_only": false]
        let rule = try EmptySourceFileRule(configuration: strict)
        #expect(rule.validate(file: SwiftLintFile(contents: contents)).count == 1)
        #expect(try lint(contents, configuration: strict).isEmpty)
    }

    @Test(arguments: [
        ("", 1, 1),
        ("\n", 2, 1),
        ("// 😀", 1, 6),
        ("// 😀\n", 2, 1),
        ("#!/usr/bin/env swift", 1, 21),
        ("#!/usr/bin/env swift\n", 2, 1),
        ("#sourceLocation(file: \"x.swift\", line: 42)\n", 2, 1),
    ])
    func reportersReceivePhysicalEOFLocation(contents: String, line: Int, column: Int) throws {
        let violations = try lint(contents, configuration: [
            "allow_comment_only": false,
            "allow_directive_only": false,
        ])
        let json = JSONReporter.generateReport(violations)
        let entries = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        let entry = try #require(entries.first)
        #expect(entry["line"] as? Int == line)
        #expect(entry["character"] as? Int == column)
        let checkstyle = CheckstyleReporter.generateReport(violations)
        #expect(checkstyle.contains("line=\"\(line)\" column=\"\(column)\""))
    }
}
