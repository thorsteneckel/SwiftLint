import Foundation
import SourceKittenFramework
import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

/// Flags for a real, prebuilt Cuckoo module and its transitive dependencies as a JSON string array.
@Suite(.rulesRegistered, .sourceKitRequestsWithoutRule)
struct CuckooConstantThenIntegrationTests {
    #if os(macOS)
    @Test(.temporaryDirectory, .enabled(if: ProcessInfo.processInfo.environment["SWIFTLINT_CUCKOO_SWIFTC_ARGS"] != nil))
    func checksRealCuckooOverloadsAndCustomLiterals() throws {
        let flags = try #require(ProcessInfo.processInfo.environment["SWIFTLINT_CUCKOO_SWIFTC_ARGS"])
        let moduleArguments = try JSONDecoder().decode([String].self, from: Data(flags.utf8))
        let directory = URL.cwd
        let path = directory.appending(path: "CuckooConstantFixture.swift")
        let source = """
            import Cuckoo
            struct SideEffectfulIntegerLiteral: ExpressibleByIntegerLiteral {
                init(integerLiteral: Int) {}
            }
            struct Other {
                func then(_ f: (Int) -> Int) {}
            }
            func check(_ intStub: ProtocolStubFunction<Int, Int>,
                       _ anyStub: ProtocolStubFunction<Int, Any>, _ other: Other) {
                intStub.then { _ in 42 }
                intStub.then { _ in 42 }.thenReturn(7)
                anyStub.then { (_) -> SideEffectfulIntegerLiteral in 42 }
                anyStub.then { _ in 42 }
                other.then { _ in 42 }
            }
            """
        try source.write(to: path, atomically: true, encoding: .utf8)
        let arguments = moduleArguments + [
            "-module-name",
            "CuckooConstantFixture",
            "-module-cache-path",
            directory.appending(path: "ModuleCache").path,
            path.path,
        ]
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck"] + arguments
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let findings = CuckooConstantThenRule().validate(file: file, compilerArguments: arguments)
        let lines = source.components(separatedBy: "\n")
        let expected = try ["intStub.then { _ in 42 }", "intStub.then { _ in 42 }.thenReturn(7)"].map { marker in
            let matches = lines.enumerated().filter { $0.element.trimmingCharacters(in: .whitespaces) == marker }
            return try #require(matches.onlyElement).offset + 1
        }
        #expect(findings.map(\.location.line) == expected)
    }

    private var protocolFixture: String {
        """
            protocol Counter {
                func count(_ input: Int) -> Int
                func anything(_ input: Int) -> Any
            }
            """
    }

    private var configFixture: String {
        """
            [modules.Fixture]
            sources = ["Counter.swift"]
            output = "GeneratedMocks.swift"
            """
    }

    private var clientFixture: String {
        """
            import Cuckoo
            struct SideEffectfulIntegerLiteral: ExpressibleByIntegerLiteral {
                init(integerLiteral: Int) {}
            }
            func check() {
                stub(MockCounter()) { proxy in
                    let intStub = when(proxy.count(anyInt()))
                    intStub.then { _ in 42 }
                    intStub.then { _ in 42 }.thenReturn(7)
                    let anyStub = when(proxy.anything(anyInt()))
                    anyStub.then { _ in 42 }
                    anyStub.then { (_) -> SideEffectfulIntegerLiteral in 42 }
                }
            }
            """
    }

    /// Verify the supplied build attestation and artifact hashes before using the generator.
    @Test(.temporaryDirectory, .enabled(if:
        ProcessInfo.processInfo.environment["SWIFTLINT_CUCKOO_SWIFTC_ARGS"] != nil &&
        ProcessInfo.processInfo.environment["SWIFTLINT_CUCKOO_GENERATOR"] != nil))
    func checksGeneratedCuckooMock() throws {
        let env = ProcessInfo.processInfo.environment
        let flags = try #require(env["SWIFTLINT_CUCKOO_SWIFTC_ARGS"])
        let moduleArguments = try JSONDecoder().decode([String].self, from: Data(flags.utf8))
        let generator = try #require(env["SWIFTLINT_CUCKOO_GENERATOR"])
        try #require(generator.hasPrefix("/"))
        let manifestJSON = try #require(env["SWIFTLINT_CUCKOO_PROVENANCE"])
        let manifest = try JSONDecoder().decode(CuckooFixtureProvenance.self, from: Data(manifestJSON.utf8))
        try verifyProvenance(manifest, generator: generator, compilerArguments: moduleArguments)
        let directory = URL.cwd
        let protocolPath = directory.appending(path: "Counter.swift")
        let mockPath = directory.appending(path: "GeneratedMocks.swift")
        let sourcePath = directory.appending(path: "GeneratedMockUsage.swift")
        let configPath = directory.appending(path: "Cuckoofile.toml")
        try protocolFixture.write(to: protocolPath, atomically: true, encoding: .utf8)
        try configFixture.write(to: configPath, atomically: true, encoding: .utf8)
        let source = clientFixture
        try source.write(to: sourcePath, atomically: true, encoding: .utf8)
        let generate = Process()
        generate.executableURL = URL(filePath: generator)
        generate.currentDirectoryURL = directory
        var generatorEnvironment = env
        generatorEnvironment.removeValue(forKey: "CUCKOO_OVERRIDE_OUTPUT")
        generatorEnvironment.removeValue(forKey: "CUCKOO_MODULE_NAME")
        generatorEnvironment.removeValue(forKey: "PROJECT_DIR")
        generate.environment = generatorEnvironment
        generate.arguments = ["--configuration", configPath.path]
        try generate.run()
        generate.waitUntilExit()
        try #require(generate.terminationStatus == 0)
        let mock = try String(contentsOf: mockPath, encoding: .utf8)
        try #require(mock.contains("MockCounter"))
        let arguments = moduleArguments + [
            "-module-name",
            "CuckooGeneratedFixture",
            "-module-cache-path",
            directory.appending(path: "ModuleCache").path,
            sourcePath.path,
            protocolPath.path,
            mockPath.path,
        ]
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck"] + arguments
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)
        let file = try #require(SwiftLintFile(path: sourcePath, isTestFile: true))
        let findings = CuckooConstantThenRule().validate(file: file, compilerArguments: arguments)
        #expect(findings.compactMap(\.location.line) == [8, 9])
    }

    /// A project-provided generated-mock fixture, never copied or rewritten by this test.
    private struct GeneratedFixture: Decodable {
        let source: String
        let supportSources: [String]
        let compilerArguments: [String]
        let expectedLines: [Int]
    }

    @Test(.temporaryDirectory,
          .enabled(if: ProcessInfo.processInfo.environment["SWIFTLINT_CUCKOO_GENERATED_FIXTURE"] != nil))
    func checksGeneratedMockFixture() throws {
        let json = try #require(ProcessInfo.processInfo.environment["SWIFTLINT_CUCKOO_GENERATED_FIXTURE"])
        let fixture = try JSONDecoder().decode(GeneratedFixture.self, from: Data(json.utf8))
        try #require(fixture.source.hasPrefix("/") && fixture.supportSources.allSatisfy { $0.hasPrefix("/") })
        try #require(!fixture.expectedLines.isEmpty)
        let path = URL(filePath: fixture.source)
        let arguments = fixture.compilerArguments + [
            "-module-name",
            "CuckooGeneratedFixture",
            "-module-cache-path",
            URL.cwd.appending(path: "ModuleCache").path,
        ] + [fixture.source] + fixture.supportSources
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck"] + arguments
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let findings = CuckooConstantThenRule().validate(file: file, compilerArguments: arguments)
        #expect(findings.compactMap(\.location.line) == fixture.expectedLines)
    }
    #endif
}
