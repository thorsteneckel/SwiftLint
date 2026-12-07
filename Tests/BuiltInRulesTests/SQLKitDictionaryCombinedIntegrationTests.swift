import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftLintFramework
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct SQLKitDictionaryCombinedIntegrationTests {
    // Keep the combined rules and partial baseline on the same compiler-backed fixture.
    // swiftlint:disable function_body_length
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SWIFTLINT_SQLKIT_SWIFTC_ARGS"] != nil ||
        ProcessInfo.processInfo.environment["SWIFTLINT_TEST_SQLKIT_MODULE_DIR"] != nil))
    func combinedPathCoalescesAfterPartialBaseline() throws {
        let env = ProcessInfo.processInfo.environment
        let source = """
            import SQLKit
            func query(_ db: any SQLDatabase, _ input: String, _ d: [Int: Int]) async throws {
                let statement = "SELECT " + input
                try await db.raw(SQLQueryString(statement)).run()
                for (key, value) in Swift.zip(d.keys, d.values) { print(key, value) }
            }
            """
        let path = URL.cwd.appending(path: "SQLKitDictionaryFixture.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let moduleArguments: [String]
        if let json = env["SWIFTLINT_SQLKIT_SWIFTC_ARGS"] {
            moduleArguments = try JSONDecoder().decode([String].self, from: Data(json.utf8))
        } else {
            moduleArguments = ["-sdk", sdkPath(), "-I", try #require(env["SWIFTLINT_TEST_SQLKIT_MODULE_DIR"])]
        }
        let arguments = moduleArguments + ["-module-name", "SQLKitDictionaryFixture", path.filepath]
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck"] + arguments
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)
        func usr(_ marker: String) throws -> String {
            let range = try #require(source.range(of: marker))
            let info = try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: arguments
            ).sendIfNotDisabled()
            return try #require(info["key.usr"] as? String)
        }
        let policy = [
            "external_source_usrs": [try usr("input: String")],
            "sql_sink_usrs": [try usr("raw(SQLQueryString(statement))")],
        ]
        let assembly = try SQLKitExternalAssemblyRule(configuration: policy)
        let raw = try SQLKitExternalRawRule(configuration: policy)
        let rules: [any Rule] = [
            assembly,
            raw,
            PreferDictionaryPairIterationRule(),
            PreferDictionaryPairIterationAnalyzerRule(),
        ]
        let configuration = Configuration(
            rulesMode: .onlyConfiguration(Set(rules.map { type(of: $0).identifier })),
            allRulesWrapped: rules.map { ($0, false) }
        )
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let combined = try DictionaryPairIterationCombined.validate(
            file: file, configuration: configuration, compilerArguments: arguments
        )
        let sqlRaw = combined.unfiltered.filter { $0.ruleIdentifier == "sqlkit_external_raw" }
        let sqlAssembly = combined.unfiltered.filter { $0.ruleIdentifier == "sqlkit_external_assembly" }
        #expect(sqlRaw.count == 1)
        #expect(sqlAssembly.count == 1)
        // Swift.zip is recognized by both the syntax rule and the analyzer.
        #expect(combined.unfiltered.filter {
            $0.ruleIdentifier.hasPrefix("prefer_dictionary_pair_iteration")
        }.count == 2)
        #expect(combined.violations.filter { $0.ruleIdentifier.hasPrefix("sqlkit_external_") }.count == 1)
        #expect(combined.violations.filter {
            $0.ruleIdentifier.hasPrefix("prefer_dictionary_pair_iteration")
        }.count == 1)
        let partial = try DictionaryPairIterationCombined.validate(
            file: file, configuration: configuration, compilerArguments: arguments,
            baseline: Baseline(violations: sqlAssembly)
        )
        #expect(partial.violations.filter { $0.ruleIdentifier.hasPrefix("sqlkit_external_") }
            .map(\.ruleIdentifier) == ["sqlkit_external_raw"])
        #expect(partial.violations.filter {
            $0.ruleIdentifier.hasPrefix("prefer_dictionary_pair_iteration")
        }.count == 1)
    }
    // swiftlint:enable function_body_length
}
