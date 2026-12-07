import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct UnusedVaporParameterRuleTests {
    @Test
    func findsLiteralNamedParameter() throws {
        let visitor = UnusedVaporParameterVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: "func configure() { app.get(\"users\", \":id\") { _ in \"ok\" } }"))
        let candidate = try #require(visitor.candidates.first)
        #expect(visitor.candidates.count == 1)
        #expect(candidate.name == "id")
    }

    @Test(arguments: [
        "app.get(\"users\", \":id\") { req in req.parameters.get(\"id\") }",
        "app.get(\"users\", \":id\") { req in helper(req) }",
        "app.get(\"users\", \":id\") { req in req.parameters.get(key) }",
        "app.get(\"users\", path) { _ in \"ok\" }",
        "app.grouped(path).get(\":id\") { _ in \"ok\" }",
        "app.grouped(\"users\").get(\":id\") { req in helper(req) }",
        "app.get(\"users\", \"*\") { _ in \"ok\" }",
        "app.get(\"users\", \"**\") { _ in \"ok\" }",
        "app.get(\"users\") { req in req.parameters.get(\"missing\") }",
    ])
    func ignoresUnresolvedOrDifferentCases(statement: String) {
        let visitor = UnusedVaporParameterVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: "func configure() { \(statement) }"))
        #expect(visitor.candidates.isEmpty)
    }

    @Test
    func findsLiteralGroupAndRouteParameters() {
        let visitor = UnusedVaporParameterVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: #"func f() { app.grouped(":team").get(":id") { _ in "ok" } }"#))
        #expect(visitor.candidates.map(\.name) == ["team", "id"])
        #expect(visitor.candidates.allSatisfy { $0.grouped != nil })
    }
    #if os(macOS)
    // Keep the Vapor and lookalike symbol checks on the same real-module fixture.
    // swiftlint:disable function_body_length
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SWIFTLINT_VAPOR_FLUENT_SWIFTC_ARGS"] != nil))
    func checksRealVaporRouteAndRejectsForeignExtension() throws {
        let flags = try #require(ProcessInfo.processInfo.environment["SWIFTLINT_VAPOR_FLUENT_SWIFTC_ARGS"])
        let moduleArguments = try JSONDecoder().decode([String].self, from: Data(flags.utf8))
        let source = """
            import Vapor
            extension Application {
                func get(_ first: String, _ second: String, use: (Request) -> String) {}
                func grouped(_ first: String, _ second: String) -> any RoutesBuilder { fatalError() }
            }
            func configure(_ app: Application) {
                app.get(":id") { _ in "ok" }
                app.get("users", ":other") { _ in "ok" }
                app.grouped(":team").get(":item") { _ in "ok" }
                app.grouped(":id").get(":id") { _ in "ok" }
                app.grouped(":team").get(":used") { req in req.parameters.get("used") ?? "" }
                app.grouped("local", ":fake").get(":notVapor") { _ in "ok" }
            }
            """
        let path = URL.cwd.appending(path: "VaporRouteProbe.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let args = moduleArguments + [
            "-module-name",
            "VaporRouteProbe",
            "-module-cache-path",
            URL.cwd.appending(path: "ModuleCache").filepath,
            path.filepath,
        ]
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck"] + args
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)
        func cursor(_ needle: String) throws -> [String: any SourceKitRepresentable] {
            let range = try #require(source.range(of: needle))
            return try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: args
            ).sendIfNotDisabled()
        }
        let registration = try #require(try cursor("configure(")["key.usr"] as? String)
        let vapor = try cursor("get(\":id\")")
        let foreign = try cursor("get(\"users\"")
        let vaporUSR = try #require(vapor["key.usr"] as? String)
        let foreignUSR = try #require(foreign["key.usr"] as? String)
        let grouped = try cursor("grouped(\":team\")")
        let groupedUSR = try #require(grouped["key.usr"] as? String)
        let groupedGet = try cursor("get(\":item\")")
        let groupedGetUSR = try #require(groupedGet["key.usr"] as? String)
        let foreignGroup = try cursor("grouped(\"local\"")
        #expect(foreignGroup["key.modulename"] as? String == "VaporRouteProbe")
        #expect(vapor["key.modulename"] as? String == "Vapor" &&
            vapor["key.name"] as? String == "get(_:use:)" &&
            foreign["key.modulename"] as? String == "VaporRouteProbe")
        let receiver = try cursor("app.get(\":id\")")
        #expect(["Application", "Vapor.Application"].contains(receiver["key.typename"] as? String ?? ""))
        var rule = UnusedVaporParameterRule()
        try rule.configuration.apply(configuration: [
            "complete_registration_usrs": [registration],
            "vapor_get_usrs": [vaporUSR, foreignUSR, groupedGetUSR],
            "vapor_grouped_usrs": [groupedUSR],
        ])
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let findings = rule.validate(file: file, compilerArguments: args)
        let lines = source.components(separatedBy: "\n")
        let expected: [(String, String, Int)] = [
            ("app.get(\":id\")", "id", 0),
            ("app.grouped(\":team\").get(\":item\")", "team", 0),
            ("app.grouped(\":team\").get(\":item\")", "item", 0),
            ("app.grouped(\":id\").get(\":id\")", "id", 0),
            ("app.grouped(\":id\").get(\":id\")", "id", 1),
        ]
        let positions = try expected.map { lineMarker, name, occurrence in
            let line = try #require(lines.first { $0.contains(lineMarker) })
            let lineRange = try #require(source.range(of: line))
            let ranges = line.ranges(of: ":" + name)
            let range = try #require(ranges.dropFirst(occurrence).first)
            let offset = source[..<lineRange.lowerBound].utf8.count + line[..<range.lowerBound].utf8.count
            return Location(file: file, byteOffset: ByteCount(offset))
        }
        #expect(findings.map(\.location) == positions)
        #expect(findings.map(\.reason) == expected.map { "Route parameter '\($0.1)' is not used by the handler" })
        #expect(UnusedVaporParameterRule().validate(file: file, compilerArguments: args).isEmpty)
    }
    // swiftlint:enable function_body_length
    #endif
}
