import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftLintFramework
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct SQLKitExternalRawRuleTests {
    @Test(.enabled(if: (ProcessInfo.processInfo.environment["SWIFTLINT_SQLKIT_SWIFTC_ARGS"] != nil ||
        ProcessInfo.processInfo.environment["SWIFTLINT_TEST_SQLKIT_MODULE_DIR"] != nil
    )))  // swiftlint:disable:next function_body_length
    func reportsExternalRawValuesAndLeavesAssemblyToItsRule() throws {
        let env = ProcessInfo.processInfo.environment
        let source = #"""
            import SQLKit
            func query(_ db: any SQLDatabase, _ input: String, _ forwarded: SQLQueryString) async throws {
                let alias = input
                try await db.raw(SQLQueryString(input)).run()
                try await db.raw(SQLQueryString(alias)).run()
                try await db.raw(forwarded).run()
                let assembled = "SELECT id FROM users ORDER BY " + input
                try await db.raw(SQLQueryString(assembled)).run()
                try await db.raw(SQLQueryString(assembled)).run()
                _ = db.raw(SQLQueryString(input))
                try await db.raw(SQLQueryString("SELECT 1")).run()
                try await db.raw("SELECT * FROM users WHERE name = \(bind: input)").run()
                try await db.raw("SELECT \(ident: input) FROM users").run()
                await discard(try await db.raw(SQLQueryString("discard " + input)).run())
                let directResult = try await db.raw(SQLQueryString(assembled)).all()
                _ = directResult
            }
            func discard<T>(_ value: @autoclosure () async throws -> T) async {}
            func legacy(_ db: any SQLDatabase, _ legacyInput: String) async throws {
                try await db.raw("SELECT \(raw: legacyInput)").run()
                try await db.raw("SELECT \(legacyInput)").run()
            }
            extension DefaultStringInterpolation {
                mutating func appendInterpolation(unsafeRaw value: String) { appendLiteral("fixed") }
                mutating func appendInterpolation(raw value: String) { appendLiteral("fixed") }
                mutating func appendInterpolation(_ value: String) { appendLiteral("fixed") }
            }
            func deadGuard(_ db: any SQLDatabase, _ deadGuardInput: String) async throws {
                guard false else { return }
                try await db.raw(SQLQueryString("guard " + deadGuardInput)).run()
            }
            func deadIf(_ db: any SQLDatabase, _ deadIfInput: String) async throws {
                if true { return }
                try await db.raw(SQLQueryString("if " + deadIfInput)).run()
            }
            enum ProbeError: Error { case stopped }
            struct QueryPrefix {}
            func + (lhs: QueryPrefix, rhs: String) -> String { "SELECT 1" }
            func customOperator(_ db: any SQLDatabase, _ customInput: String) async throws {
                let prefix = QueryPrefix()
                let discarded = prefix + customInput
                try await db.raw(SQLQueryString(discarded)).run()
                let shadow: String = "\(unsafeRaw: customInput)"
                try await db.raw(SQLQueryString(shadow)).run()
                let rawShadow: String = "\(raw: customInput)"
                try await db.raw(SQLQueryString(rawShadow)).run()
                let plainShadow: String = "\(customInput)"
                try await db.raw(SQLQueryString(plainShadow)).run()
                throw ProbeError.stopped
                try await db.raw(SQLQueryString("dead " + customInput)).run()
            }
            """#
        let path = URL.cwd.appending(path: "SQLKitRawFixture.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let moduleArguments: [String]
        if let json = env["SWIFTLINT_SQLKIT_SWIFTC_ARGS"] {
            moduleArguments = try JSONDecoder().decode([String].self, from: Data(json.utf8))
        } else {
            moduleArguments = ["-sdk", sdkPath(), "-I", try #require(env["SWIFTLINT_TEST_SQLKIT_MODULE_DIR"])]
        }
        let args = moduleArguments + [
            "-module-name",
            "RuleFixture",
            "-module-cache-path",
            URL.cwd.appending(path: "ModuleCache").filepath,
            path.filepath,
        ]
        #if os(macOS)
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck"] + args
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)
        #endif
        func info(_ marker: String) throws -> [String: any SourceKitRepresentable] {
            let range = try #require(source.range(of: marker))
            let offset = source.utf8.distance(from: source.utf8.startIndex, to: range.lowerBound)
            return try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(offset), arguments: args
            ).sendIfNotDisabled()
        }
        let sourceUSR = try #require(info("input: String")["key.usr"] as? String)
        let customUSR = try #require(info("customInput: String")["key.usr"] as? String)
        let additionalUSRs = try ["deadGuardInput: String", "deadIfInput: String"].map {
            try #require(info($0)["key.usr"] as? String)
        }
        let customOperator = try info("+ customInput")
        #expect((customOperator["key.usr"] as? String) != "s:SS1poiyS2S_SStFZ")
        let sinkUSR = try #require(info("raw(SQLQueryString(input))")["key.usr"] as? String)
        let forwardedUSR = try #require(info("forwarded: SQLQueryString")["key.usr"] as? String)
        let config = [
            "external_source_usrs": [sourceUSR, forwardedUSR, customUSR] + additionalUSRs,
            "sql_sink_usrs": [sinkUSR],
        ]
        var rule = SQLKitExternalRawRule()
        #expect(rule.validate(file: file, compilerArguments: args).isEmpty)
        try rule.configuration.apply(configuration: config)
        let rawFindings = rule.validate(file: file, compilerArguments: args)
        #expect(rawFindings.map(\.location.line) == [4, 5, 6, 7])
        let legacyUSR = try #require(info("legacyInput: String")["key.usr"] as? String)
        let legacyRule = try SQLKitExternalRawRule(configuration: [
            "external_source_usrs": [legacyUSR],
            "sql_sink_usrs": [sinkUSR],
        ])
        let legacyFindings = legacyRule.validate(file: file, compilerArguments: args)
        let legacyLines = source.components(separatedBy: "\n")
        #expect(legacyFindings.map(\.location.line) == [
            try #require(legacyLines.firstIndex { $0.contains("raw: legacyInput") }) + 1,
            try #require(legacyLines.firstIndex { $0.contains("SELECT \\(legacyInput)") }) + 1,
        ])
        #expect(rule.validate(file: file, compilerArguments: []).isEmpty)
        let assemblyType = try #require(RuleRegistry.shared.rule(forID: "sqlkit_external_assembly"))
        do {
            let assembly = try assemblyType.init(configuration: config)
            let assemblyFindings = assembly.validate(file: file, compilerArguments: args)
            #expect(assemblyFindings.map(\.location.line) == [7])
            func lint(
                _ rules: [any Rule],
                _ contents: String,
                baseline: Baseline? = nil,
                benchmark: Bool = false,
                forceSeverity: ViolationSeverity? = nil
            ) throws -> [StyleViolation] {
                try contents.write(to: path, atomically: true, encoding: .utf8)
                let current = try #require(SwiftLintFile(path: path, isTestFile: true))
                let mode = Configuration.RulesMode.onlyConfiguration(Set(rules.map { type(of: $0).identifier }))
                let configuration = Configuration(rulesMode: mode, allRulesWrapped: rules.map { ($0, false) })
                let storage = RuleStorage()
                let collected = Linter(file: current, configuration: configuration, compilerArguments: args)
                    .collect(into: storage)
                let findings = benchmark
                    ? collected.styleViolationsAndRuleTimes(using: storage, preservingSQLKitAlternatives: true).0
                    : collected.styleViolations(using: storage, preservingSQLKitAlternatives: true)
                let adjusted = findings.map { finding in
                    forceSeverity.map { finding.with(severity: $0) } ?? finding
                }
                return collected.deduplicateSQLKitViolations(baseline?.filter(adjusted) ?? adjusted)
            }
            let rawOnly = try lint([rule], source)
            #expect(rawOnly.filter { $0.ruleIdentifier == SQLKitExternalRawRule.identifier }.count == 4)
            let both = try lint([rule, assembly], source)
            #expect(both.filter { $0.ruleIdentifier == SQLKitExternalRawRule.identifier }.count == 3)
            #expect(both.filter { $0.ruleIdentifier == "sqlkit_external_assembly" }.count == 1)
            let roundTripBaseline = Baseline(violations: rawFindings + assemblyFindings)
            #expect(try lint([rule, assembly], source, baseline: roundTripBaseline).isEmpty)
            #expect(try lint([rule, assembly], source, baseline: roundTripBaseline, benchmark: true).isEmpty)
            let baseline = Baseline(violations: assemblyFindings)
            let baselineFiltered = try lint([rule, assembly], source, baseline: baseline)
            #expect(baselineFiltered.filter { $0.ruleIdentifier == SQLKitExternalRawRule.identifier }.count == 4)
            #expect(!baselineFiltered.contains { $0.ruleIdentifier == "sqlkit_external_assembly" })
            var errorRule = SQLKitExternalRawRule()
            try errorRule.configuration.apply(configuration: [
                "severity": "error",
                "external_source_usrs": [sourceUSR, forwardedUSR, customUSR] + additionalUSRs,
                "sql_sink_usrs": [sinkUSR],
            ])
            let errorFindings = try lint([errorRule, assembly], source)
            #expect(errorFindings.filter { $0.ruleIdentifier == SQLKitExternalRawRule.identifier }.count == 4)
            #expect(!errorFindings.contains { $0.ruleIdentifier == "sqlkit_external_assembly" })
            #expect(errorFindings.allSatisfy { $0.severity == .error })
            for severity in [ViolationSeverity.warning, .error] {
                let normal = try lint([errorRule, assembly], source, forceSeverity: severity)
                let benchmark = try lint([errorRule, assembly], source, benchmark: true, forceSeverity: severity)
                let emptyBaseline = Baseline(violations: [])
                let filtered = try lint([errorRule, assembly], source, baseline: emptyBaseline, forceSeverity: severity)
                #expect(normal.map(\.ruleIdentifier).sorted() == benchmark.map(\.ruleIdentifier).sorted())
                #expect(normal.map(\.ruleIdentifier).sorted() == filtered.map(\.ruleIdentifier).sorted())
                #expect(normal.filter { $0.ruleIdentifier == "sqlkit_external_assembly" }.count == 1)
            }
            let inlineDisabled = source.replacingOccurrences(
                of: "let assembled =",
                with: "// swiftlint:disable:next sqlkit_external_assembly\n    let assembled ="
            )
            let disabled = try lint([rule, assembly], inlineDisabled)
            #expect(disabled.filter { $0.ruleIdentifier == SQLKitExternalRawRule.identifier }.count == 4)
            #expect(!disabled.contains { $0.ruleIdentifier == "sqlkit_external_assembly" })
            let differentPolicy = try assemblyType.init(configuration: [
                "external_source_usrs": [sourceUSR, "s:unused"],
                "sql_sink_usrs": [sinkUSR],
            ])
            let different = try lint([rule, differentPolicy], source)
            #expect(different.filter { $0.ruleIdentifier == SQLKitExternalRawRule.identifier }.count == 4)
            #expect(different.filter { $0.ruleIdentifier == "sqlkit_external_assembly" }.count == 1)
        }
    }
}
