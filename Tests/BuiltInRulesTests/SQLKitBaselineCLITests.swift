import Foundation
import SourceKittenFramework
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct SQLKitBaselineCLITests {
    @Test(.enabled(if: (ProcessInfo.processInfo.environment["SWIFTLINT_SQLKIT_SWIFTC_ARGS"] != nil ||
        ProcessInfo.processInfo.environment["SWIFTLINT_TEST_SQLKIT_MODULE_DIR"] != nil) &&
        ProcessInfo.processInfo.environment["SWIFTLINT_TEST_EXECUTABLE"] != nil
    ))  // swiftlint:disable:next function_body_length
    func cliWritesAndReadsBothAlternativesAcrossSeverityAndBenchmarkModes() throws {
        let env = ProcessInfo.processInfo.environment
        let executable = try #require(env["SWIFTLINT_TEST_EXECUTABLE"])
        let directory = URL.cwd
        let sourcePath = directory.appending(path: "SQLKitCLI.swift")
        let commandsPath = directory.appending(path: "compile_commands.json")
        let configPath = directory.appending(path: "swiftlint.json")
        let baselinePath = directory.appending(path: "baseline.json")
        let reportPath = directory.appending(path: "report.json")
        let source = #"""
            import SQLKit
            func query(_ db: any SQLDatabase, _ input: String) async throws {
                let statement = "SELECT id FROM users WHERE name = " + input
                try await db.raw(SQLQueryString(statement)).run()
            }
            """#
        try source.write(to: sourcePath, atomically: true, encoding: .utf8)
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
            sourcePath.filepath,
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
                file: sourcePath.filepath, offset: ByteCount(offset), arguments: args
            ).sendIfNotDisabled()
        }
        let sourceUSR = try #require(info("input: String")["key.usr"] as? String)
        let sinkUSR = try #require(info("raw(SQLQueryString(statement))")["key.usr"] as? String)
        let compileDB: [[String: Any]] = [["file": sourcePath.filepath, "arguments": ["swiftc"] + args]]
        try JSONSerialization.data(withJSONObject: compileDB).write(to: commandsPath)
        let policy: [String: Any] = ["external_source_usrs": [sourceUSR], "sql_sink_usrs": [sinkUSR]]
        var errorPolicy = policy
        errorPolicy["severity"] = "error"
        let config: [String: Any] = [
            "analyzer_rules": ["sqlkit_external_assembly", "sqlkit_external_raw"],
            "sqlkit_external_assembly": policy,
            "sqlkit_external_raw": errorPolicy,
        ]
        try JSONSerialization.data(withJSONObject: config).write(to: configPath)
        func run(_ extra: [String]) throws -> (Int32, [[String: Any]]) {
            try? FileManager.default.removeItem(at: reportPath)
            let process = Process()
            process.executableURL = URL(filePath: executable)
            process.currentDirectoryURL = directory
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.arguments = [
                "analyze",
                "--quiet",
                "--config",
                configPath.filepath,
                "--compile-commands",
                commandsPath.filepath,
                "--reporter",
                "json",
                "--output",
                reportPath.filepath,
            ] + extra + [sourcePath.filepath]
            try process.run()
            process.waitUntilExit()
            let data = try Data(contentsOf: reportPath)
            let json = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
            return (process.terminationStatus, json)
        }
        for mode in [[], ["--strict"], ["--lenient"], ["--benchmark"], ["--benchmark", "--strict"]] {
            let (initialStatus, initialReport) = try run(mode + ["--write-baseline", baselinePath.filepath])
            #expect(initialStatus == (mode.contains("--lenient") ? 0 : 2))
            let initialFinding = try #require(initialReport.onlyElement)
            let adjusted = mode.contains("--strict") || mode.contains("--lenient")
            #expect(initialFinding["rule_id"] as? String ==
                (adjusted ? "sqlkit_external_assembly" : "sqlkit_external_raw"))
            #expect(initialFinding["severity"] as? String == (mode.contains("--lenient") ? "Warning" : "Error"))
            let stored = try Baseline(fromPath: baselinePath).violations
            #expect(Set(stored.map(\.ruleIdentifier)) == ["sqlkit_external_assembly", "sqlkit_external_raw"])
            let (secondStatus, secondReport) = try run(mode + ["--baseline", baselinePath.filepath])
            #expect(secondStatus == 0)
            #expect(secondReport.isEmpty)
        }
    }
}
