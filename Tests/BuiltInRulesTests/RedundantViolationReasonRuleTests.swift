import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct RedundantViolationReasonRuleTests {
    @Test
    func usesOnlyTheSelectedRulesDescription() {
        let first = RuleDescription(identifier: "sample", name: "Sample", description: "First result", kind: .lint)
        let second = RuleDescription(identifier: "second", name: "Second", description: "Second result", kind: .lint)
        let location = Location(file: nil, line: 2, character: 1)
        let implicit = StyleViolation(ruleDescription: first, location: location)
        #expect(implicit.reason == first.description)
        #expect(StyleViolation(ruleDescription: first, location: location, reason: nil) == implicit)
        #expect(StyleViolation(ruleDescription: first, location: location, reason: first.description) == implicit)
        #expect(StyleViolation(ruleDescription: first, location: location, reason: second.description) != implicit)
    }

    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesTheReasonSelectedByTheInitializer() throws {
        let path = URL.cwd.appending(path: "Violation.swift")
        let code = """
            struct RuleDescription { let description: String }
            enum ViolationSeverity { case warning }
            struct Location {}
            struct StyleViolation {
                let reason: String
                init(ruleDescription: RuleDescription, severity: ViolationSeverity = .warning,
                     location: Location, reason: String? = nil) {
                    self.reason = reason ?? ruleDescription.description
                }
            }
            func inspect(_ rule: RuleDescription, _ other: RuleDescription, _ loc: Location) {
                _ = StyleViolation(ruleDescription: rule, location: loc, reason: rule.description)
                _ = StyleViolation(ruleDescription: rule, location: loc, reason: other.description)
                _ = StyleViolation(ruleDescription: rule, location: loc, reason: nil)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "SwiftLintCore", "-sdk", sdkPath(), path.filepath]
        let rule = RedundantViolationReasonRule()
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [12, 14])
    }
}
