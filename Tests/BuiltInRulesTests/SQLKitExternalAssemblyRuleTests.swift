import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct SQLKitExternalAssemblyRuleTests {
    @Test(.enabled(if: (ProcessInfo.processInfo.environment["SWIFTLINT_SQLKIT_SWIFTC_ARGS"] != nil ||
        ProcessInfo.processInfo.environment["SWIFTLINT_TEST_SQLKIT_MODULE_DIR"] != nil
    )))  // swiftlint:disable:next function_body_length
    func tracksExternalAssemblyToConfiguredSQLKitSink() throws {
        let env = ProcessInfo.processInfo.environment
        let source = #"""
            import SQLKit
            struct User: Decodable { let id: Int }
            func query(_ db: any SQLDatabase, _ input: String, _ trusted: String) async throws {
                let statement = "SELECT * FROM users WHERE name = " + input
                let alias = statement
                let queryObject = SQLQueryString("SELECT * FROM users WHERE id = " + input)
                try await db.raw(queryObject).run()
                try await db.raw(SQLQueryString(alias)).run()
                try await db.raw("SELECT * FROM users WHERE name = \(unsafeRaw: input)").run()
                try await db.raw("SELECT * FROM users WHERE role = \(raw: input)").run()
                try await db.raw("SELECT * FROM users WHERE alias = \(input)").run()
                let builder = db.raw(SQLQueryString(alias))
                try await builder.run()
                let allStatement = "SELECT id FROM users WHERE name = " + input
                _ = try await db.raw(SQLQueryString(allStatement)).all()
                let firstStatement = "SELECT id FROM users WHERE role = " + input
                _ = try await db.raw(SQLQueryString(firstStatement)).first()
                let decodedStatement = "SELECT id FROM users WHERE key = " + input
                _ = try await db.raw(SQLQueryString(decodedStatement)).all(decoding: User.self)
                let callbackStatement = "SELECT id FROM users WHERE alias = " + input
                try await db.raw(SQLQueryString(callbackStatement)).run { _ in }
                let unusedStatement = "DELETE FROM users WHERE name = " + input
                _ = db.raw(SQLQueryString(unusedStatement))
                let branchStatement = "DELETE FROM users WHERE role = " + input
                if false { try await db.raw(SQLQueryString(branchStatement)).run() }
                let closureStatement = "DELETE FROM users WHERE alias = " + input
                let deferred = { try await db.raw(SQLQueryString(closureStatement)).run() }
                _ = deferred
                let finite: String
                switch input { case "name": finite = "name"; default: finite = "id" }
                try await db.raw(SQLQueryString(finite)).run()
                try await db.raw(SQLQueryString(input)).run()
                try await db.raw("SELECT * FROM users WHERE name = \(bind: input)").run()
                try await db.raw(SQLQueryString("SELECT 1")).run()
                let unused = "SELECT " + input
                _ = unused
                try await db.raw(SQLQueryString("SELECT " + trusted)).run()
                let nestedStatement = "DELETE FROM users WHERE nested = " + input
                func neverCalled() async throws { try await db.raw(SQLQueryString(nestedStatement)).run() }
                await discard(try await db.raw(SQLQueryString("discard " + input)).run())
                let directResult = try await db.raw(SQLQueryString(alias)).all()
                _ = directResult
                let afterReturn = "DELETE FROM users WHERE after_return = " + input
                return;
                try await db.raw(SQLQueryString(afterReturn)).run()
            }
            func discard<T>(_ value: @autoclosure () async throws -> T) async {}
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
            func live(_ db: any SQLDatabase, _ liveInput: String) async throws {
                let liveStatement = "live " + liveInput
                try await db.raw(SQLQueryString(liveStatement)).run()
            }
            enum ProbeError: Error { case stopped }
            func forwarded(_ db: any SQLDatabase, _ incoming: SQLQueryString,
                           _ ignored: SQLQueryString) async throws {
                try await db.raw(incoming).run()
                try await db.raw(ignored).run()
            }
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
        let path = URL.cwd.appending(path: "SQLKitFixture.swift")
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
        let additionalUSRs = try ["deadGuardInput: String", "deadIfInput: String", "liveInput: String"].map {
            try #require(info($0)["key.usr"] as? String)
        }
        let customOperator = try info("+ customInput")
        #expect((customOperator["key.usr"] as? String) != "s:SS1poiyS2S_SStFZ")
        let sinkUSR = try #require(info("raw(SQLQueryString(alias))")["key.usr"] as? String)
        let initUSR = try #require(info("SQLQueryString(alias)")["key.usr"] as? String)
        let runUSR = try #require(info("run()")["key.usr"] as? String)
        #expect(runUSR.hasPrefix("s:6SQLKit") && runUSR.contains("SQLQueryBuilder"))
        #expect(sinkUSR.hasPrefix("s:6SQLKit"))
        #expect(initUSR.hasPrefix("s:6SQLKit14SQLQueryStringV"))
        var rule = SQLKitExternalAssemblyRule()
        #expect(rule.validate(file: file, compilerArguments: args).isEmpty)
        try rule.configuration.apply(configuration: [
            "external_source_usrs": [sourceUSR, customUSR] + additionalUSRs,
            "sql_sink_usrs": [sinkUSR],
        ])
        let lines = source.components(separatedBy: "\n")
        let markers = [
            "let statement =",
            "let queryObject =",
            "unsafeRaw: input",
            "raw: input",
            "alias = \\(input)",
            "let allStatement =",
            "let firstStatement =",
            "let decodedStatement =",
            "let callbackStatement =",
            "let liveStatement =",
        ]
        let expected = try markers.map { fragment in
            try #require(lines.firstIndex { $0.contains(fragment) }) + 1
        }
        #expect(rule.validate(file: file, compilerArguments: args).map(\.location.line) == expected)
        let incomingUSR = try #require(info("incoming: SQLQueryString")["key.usr"] as? String)
        let classifications = SQLKitExternalFlow(file: file, compilerArguments: args,
                                                 sourceUSRs: [incomingUSR], sinkUSRs: [sinkUSR]).classifications()
        let incoming = try #require(source.range(of: "raw(incoming)"))
        let expectedOffset = source[..<incoming.lowerBound].utf8.count
        #expect(classifications.count == 1)
        #expect(classifications.first?.sink.utf8Offset == expectedOffset)
        #expect(classifications.first?.assembly == nil)
        #expect(SQLKitExternalFlow(file: file, compilerArguments: args,
                                   sourceUSRs: [incomingUSR], sinkUSRs: [sinkUSR]).assemblyPositions().isEmpty)
        #expect(rule.validate(file: file, compilerArguments: []).isEmpty)
    }
}
