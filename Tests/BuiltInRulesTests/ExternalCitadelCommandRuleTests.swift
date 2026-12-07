import Foundation
import SourceKittenFramework
import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ExternalCitadelCommandRuleTests {
    @Test
    func requiresTheExpectedCitadelMethodIdentity() {
        #expect(ExternalCitadelCommandRule.isCitadelCommand(
            "executeCommandStream(_:environment:inShell:)", usr: "s:7Citadel9SSHClientC20executeCommandStreamExample"))
        #expect(ExternalCitadelCommandRule.isCitadelCommand(
            "executeCommandPair(_:inShell:)", usr: "s:7Citadel9SSHClientC18executeCommandPairExample"))
        #expect(!ExternalCitadelCommandRule.isCitadelCommand(
            "executeCommandPair(_:inShell:)", usr: "s:5Other9SSHClientC18executeCommandPairExample"))
        #expect(!ExternalCitadelCommandRule.isCitadelCommand(
            "executeCommandPair(_:other:)", usr: "s:7Citadel9SSHClientC18executeCommandPairExample"))
    }

    private var fixtureSource: String {
        #"""
            import Citadel
            struct OtherClient { func executeCommand(_ command: String) {} }
            struct RequestData { let path: String }
            struct SafeData { let path: String }
            enum Operation { case list, status }
            func command(for operation: Operation) -> String {
                switch operation {
                case .list: "ls"
                case .status: "uptime"
                }
            }
            func discard<T>(_ value: @autoclosure () async throws -> T) async {}
            func run(_ client: SSHClient, _ other: OtherClient, _ path: String, _ operation: Operation,
                     _ request: RequestData, _ safe: SafeData) async throws {
                func wrapper(_ command: String) async throws {
                    _ = try await client.executeCommand(command)
                }
                func deferred(_ command: String) async {
                    await discard(try await client.executeCommand(command))
                }
                await deferred(path)
                _ = try await client.executeCommand("ls \(path)")
                _ = try await client.executeCommand(path)
                _ = try await client.executeCommand("ls \(path)", inShell: true)
                _ = try await client.executeCommand(request.path)
                _ = try await client.executeCommand("ls \(request.path)")
                _ = try await client.executeCommandStream(request.path)
                _ = try await client.executeCommandPair("ls \(request.path)")
                _ = try await client.executeCommandStream("ls -la")
                _ = try await client.executeCommandPair(safe.path)
                _ = try await client.executeCommand("ls -la")
                _ = try await client.executeCommand(command(for: operation))
                other.executeCommand(path)
                let alias = path
                _ = try await client.executeCommand("ls \(alias)")
                await discard(try await wrapper(path))
                if false { try await wrapper(path) }
                let uncalled = { try await wrapper(path) }
                _ = uncalled
                try await wrapper(path)  // direct wrapper
                do {
                    func wrapper(_ command: String) async throws {}
                    try await wrapper(path)
                }
                do {
                    let alias = "fixed"
                    _ = try await client.executeCommand("ls \(alias)")
                }
            }
            """#
    }

    private func citadelModuleArguments() throws -> [String] {
        if let flags = ProcessInfo.processInfo.environment["SWIFTLINT_CITADEL_SWIFTC_ARGS"] {
            return try JSONDecoder().decode([String].self, from: Data(flags.utf8))
        }
        let moduleDir = try #require(ProcessInfo.processInfo.environment["SWIFTLINT_TEST_CITADEL_MODULE_DIR"])
        return ["-I", moduleDir]
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SWIFTLINT_TEST_CITADEL_MODULE_DIR"] != nil ||
                        ProcessInfo.processInfo.environment["SWIFTLINT_CITADEL_SWIFTC_ARGS"] != nil))
    func checksConfiguredExternalInputAtCitadelCalls() throws {
        let moduleArguments = try citadelModuleArguments()
        let source = fixtureSource
        let path = URL.cwd.appending(path: "CitadelFixture.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = moduleArguments + [
            "-module-name",
            "RuleFixture",
            "-sdk",
            sdkPath(),
            "-module-cache-path",
            URL.cwd.appending(path: "ModuleCache").path,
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
        let range = try #require(source.range(of: "path: String, _ operation"))
        let offset = source.utf8.distance(from: source.utf8.startIndex, to: range.lowerBound)
        let info = try Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(offset), arguments: args
        ).sendIfNotDisabled()
        let sourceUSR = try #require(info["key.usr"] as? String)
        var rule = ExternalCitadelCommandRule()
        #expect(rule.validate(file: file, compilerArguments: args).isEmpty)
        let requestDeclaration = try #require(source.range(of: "struct RequestData"))
        let propertyRange = try #require(
            source.range(of: "path: String", range: requestDeclaration.upperBound..<source.endIndex)
        )
        let propertyOffset = source[..<propertyRange.lowerBound].utf8.count
        let propertyInfo = try Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(propertyOffset), arguments: args
        ).sendIfNotDisabled()
        let propertyUSR = try #require(propertyInfo["key.usr"] as? String)
        try rule.configuration.apply(configuration: ["external_source_usrs": [sourceUSR, propertyUSR]])
        let findings = rule.validate(file: file, compilerArguments: args)
        let lines = source.components(separatedBy: "\n")
        let expected = try [
            #"client.executeCommand("ls \(path)")"#,
            "client.executeCommand(path)",
            #"client.executeCommand("ls \(path)", inShell:"#,
            "client.executeCommand(request.path)",
            #"client.executeCommand("ls \(request.path)")"#,
            "client.executeCommandStream(request.path)",
            #"client.executeCommandPair("ls \(request.path)")"#,
            #"client.executeCommand("ls \(alias)")"#,
            "try await wrapper(path)  // direct wrapper",
        ].map { needle in try #require(lines.firstIndex { $0.contains(needle) }) + 1 }
        #expect(findings.map(\.location.line) == expected)
        #expect(rule.validate(file: file, compilerArguments: []).isEmpty)
    }
}
