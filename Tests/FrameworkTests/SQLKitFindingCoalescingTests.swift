import Foundation
import SourceKittenFramework
import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintFramework

@Suite(.rulesRegistered, .temporaryDirectory)
struct SQLKitFindingCoalescingTests {
    @Test
    func preservesSeverityPoliciesAndBaselineAlternatives() throws {
        let sourcePath = URL.cwd.appending(path: "Policy.swift")
        try "let sql = external\n".write(to: sourcePath, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: sourcePath, isTestFile: true))
        let location = Location(file: sourcePath, line: 1, character: 11)
        let assemblyType = try #require(RuleRegistry.shared.rule(forID: "sqlkit_external_assembly"))
        let rawType = try #require(RuleRegistry.shared.rule(forID: "sqlkit_external_raw"))
        let policy = ["external_source_usrs": ["s:external"], "sql_sink_usrs": ["s:sink"]]
        let assembly = try assemblyType.init(configuration: policy)
        let raw = try rawType.init(configuration: policy)
        let mode = Configuration.RulesMode.onlyConfiguration([
            "sqlkit_external_assembly",
            "sqlkit_external_raw",
        ])
        func collected(_ rules: [any Rule]) -> CollectedLinter {
            let config = Configuration(rulesMode: mode, allRulesWrapped: rules.map { ($0, false) })
            return Linter(file: file, configuration: config, compilerArguments: [sourcePath.filepath])
                .collect(into: RuleStorage())
        }
        let linter = collected([assembly, raw])
        let assemblyWarning = StyleViolation(ruleDescription: assemblyType.description, severity: .warning,
                                             location: location)
        let rawWarning = StyleViolation(ruleDescription: rawType.description, severity: .warning, location: location)
        let rawError = rawWarning.with(severity: .error)
        #expect(linter.deduplicateSQLKitViolations([assemblyWarning, rawWarning]).map(\.ruleIdentifier)
            == ["sqlkit_external_assembly"])
        #expect(linter.deduplicateSQLKitViolations([assemblyWarning, rawError]).map(\.ruleIdentifier)
            == ["sqlkit_external_raw"])
        let assemblyError = assemblyWarning.with(severity: .error)
        #expect(linter.deduplicateSQLKitViolations([assemblyError, rawWarning]).map(\.ruleIdentifier)
            == ["sqlkit_external_assembly"])
        let baseline = Baseline(violations: [assemblyWarning])
        let filtered = baseline.filter([assemblyWarning, rawWarning])
        #expect(linter.deduplicateSQLKitViolations(filtered).map(\.ruleIdentifier) == ["sqlkit_external_raw"])
        let otherPolicy = ["external_source_usrs": ["s:external", "s:other"], "sql_sink_usrs": ["s:sink"]]
        let otherAssembly = try assemblyType.init(configuration: otherPolicy)
        #expect(collected([otherAssembly, raw]).deduplicateSQLKitViolations([assemblyWarning, rawWarning]).count == 2)
        #expect(collected([raw]).deduplicateSQLKitViolations([rawWarning]).count == 1)
    }

    @Test
    func publicBaselineFilteringPreservesCachedAlternatives() throws {
        let sourcePath = URL.cwd.appending(path: "CachedPolicy.swift")
        try "let sql = external\n".write(to: sourcePath, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: sourcePath, isTestFile: true))
        let assemblyType = try #require(RuleRegistry.shared.rule(forID: "sqlkit_external_assembly"))
        let rawType = try #require(RuleRegistry.shared.rule(forID: "sqlkit_external_raw"))
        let policy = ["external_source_usrs": ["s:external"], "sql_sink_usrs": ["s:sink"]]
        let assembly = try assemblyType.init(configuration: policy)
        let raw = try rawType.init(configuration: policy)
        let mode = Configuration.RulesMode.onlyConfiguration([
            "sqlkit_external_assembly",
            "sqlkit_external_raw",
        ])
        let configuration = Configuration(
            rulesMode: mode, allRulesWrapped: [(assembly, false), (raw, false)], cachePath: URL.cwd.path
        )
        try FileManager.default.createDirectory(at: configuration.cacheURL, withIntermediateDirectories: true)
        let location = Location(file: sourcePath, line: 1, character: 11)
        let assemblyFinding = StyleViolation(ruleDescription: assemblyType.description, location: location)
        let rawFinding = StyleViolation(ruleDescription: rawType.description, location: location)
        let cache = LinterCache(configuration: configuration)
        cache.cache(violations: [assemblyFinding, rawFinding], forFile: sourcePath, configuration: configuration)
        try cache.save()
        let reloaded = LinterCache(configuration: configuration)
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: configuration, cache: reloaded,
                            compilerArguments: [sourcePath.filepath]).collect(into: storage)
        let original = linter.uncoalescedStyleViolations(using: storage)
        #expect(original.count == 2)
        #expect(linter.styleViolations(using: storage) == original)
        let timed = linter.styleViolationsAndRuleTimes(using: storage).0
        #expect(timed == original)
        let partial = Baseline(violations: [assemblyFinding])
        #expect(partial.filter(linter.styleViolations(using: storage)).map(\.ruleIdentifier)
            == ["sqlkit_external_raw"])
        #expect(partial.filter(timed).map(\.ruleIdentifier) == ["sqlkit_external_raw"])
        #expect(linter.styleViolations(using: storage, baseline: partial).map(\.ruleIdentifier)
            == ["sqlkit_external_raw"])
        #expect(linter.styleViolations(using: storage, baseline: Baseline(violations: original)).isEmpty)
    }
}
