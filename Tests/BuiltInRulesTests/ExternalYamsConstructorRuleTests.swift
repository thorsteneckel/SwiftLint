import Foundation
import SourceKittenFramework
import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ExternalYamsConstructorRuleTests {
    @Test
    func discoversModulePathsAndHonorsOverrides() throws {
        let root = URL.cwd.appending(path: "build")
        let moduleDir = root.appending(path: "arm64-apple-macosx/debug/Modules")
        let cyamlDir = root.appending(path: "checkouts/Yams/Sources/CYaml/include")
        try FileManager.default.createDirectory(at: moduleDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cyamlDir, withIntermediateDirectories: true)
        try Data().write(to: moduleDir.appending(path: "Yams.swiftmodule"))
        try Data().write(to: cyamlDir.appending(path: "module.modulemap"))
        let executable = root.appending(path: "arm64-apple-macosx/debug/Tests.xctest/Contents/MacOS/Tests")
        let discovered = try #require(YamsModulePaths.resolve(startingAt: [executable], environment: [:]))
        #expect(discovered.moduleDir == moduleDir.standardizedFileURL.resolvingSymlinksInPath())
        #expect(discovered.cyamlDir == cyamlDir.standardizedFileURL.resolvingSymlinksInPath())
        let invalid = ["SWIFTLINT_TEST_YAMS_MODULE_DIR": root.appending(path: "missing").path]
        #expect(YamsModulePaths.resolve(startingAt: [executable], environment: invalid) == nil)
        let overrides = [
            "SWIFTLINT_TEST_YAMS_MODULE_DIR": moduleDir.path,
            "SWIFTLINT_TEST_YAMS_CYAML_DIR": cyamlDir.path,
        ]
        #expect(YamsModulePaths.resolve(startingAt: [], environment: overrides) == discovered)
    }

    @Test
    func ancestorWalkStopsAtRootAndPreservesParents() {
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        #expect(YamsModulePaths.ancestorURLs(startingAt: root).map(\.path) == ["/"])
        let nested = URL.temporaryDirectory.appending(path: "build/debug/Tests.xctest/Contents/MacOS/Tests")
        let ancestors = YamsModulePaths.ancestorURLs(startingAt: nested)
        #expect(ancestors.last?.path == "/")
        #expect(ancestors.map(\.path).contains(nested.standardizedFileURL.resolvingSymlinksInPath()
            .deletingLastPathComponent().path))
        #expect(Set(ancestors.map(\.path)).count == ancestors.count)
    }

    #if os(macOS)
    private var fixtureSource: String {
        """
            import Yams
            func externalYAML() -> String { CommandLine.arguments.last ?? "first: &x !Action do\\nsecond: *x" }
            func trustedYAML() -> String { "hello: world" }
            func action(_ value: String) -> String { print(value); return value }
            func effectfulConstructor() -> Constructor {
                var map = Constructor.defaultScalarMap
                map["!Action"] = { action($0.string) }
                return Constructor(map)
            }
            func dataConstructor() -> Constructor { Constructor() }
            struct Model: Decodable { let value: String }
            struct OtherParser {
                static func load(yaml: String, _ resolver: Resolver, _ constructor: Constructor) -> Any? { nil }
            }
            func run() throws {
                // External documents may include both a tagged value and an alias referring to it.
                _ = try Yams.load(yaml: externalYAML(), .default, effectfulConstructor())
                _ = try Yams.load(yaml: trustedYAML(), .default, effectfulConstructor())
                _ = try Yams.load(yaml: "first: &x !Action do\\nsecond: *x", .default, effectfulConstructor())
                _ = try Yams.load(yaml: externalYAML(), .default, dataConstructor())
                _ = try Yams.load(yaml: externalYAML())
                _ = try YAMLDecoder().decode(Model.self, from: externalYAML())
                _ = OtherParser.load(yaml: externalYAML(), .default, effectfulConstructor())
            }
            """
    }

    @Test
    func checksConfiguredSourceAndEffectfulConstructor() throws {
        let starts = [
            Bundle.main.executableURL, Bundle(for: YamsTestBundleMarker.self).bundleURL,
            CommandLine.arguments.first.map { URL(fileURLWithPath: $0) },
        ].compactMap(\.self)
        let paths = try #require(
            YamsModulePaths.resolve(startingAt: starts, environment: ProcessInfo.processInfo.environment),
            "Yams.swiftmodule or CYaml module.modulemap not found. Set the SWIFTLINT_TEST_YAMS_* directory overrides."
        )
        let moduleDir = paths.moduleDir.path
        let cyamlDir = paths.cyamlDir.path
        let source = fixtureSource
        let path = URL.cwd.appending(path: "YamsFixture.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = [
            "-module-name", "RuleFixture", "-sdk", sdkPath(), "-I", moduleDir, "-I", cyamlDir,
            "-module-cache-path", URL.cwd.appending(path: "ModuleCache").filepath, path.filepath,
        ]
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck"] + args
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)
        func info(_ marker: String) throws -> [String: any SourceKitRepresentable] {
            let range = try #require(source.range(of: marker))
            let offset = source.utf8.distance(from: source.utf8.startIndex, to: range.lowerBound)
            return try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(offset), arguments: args
            ).sendIfNotDisabled()
        }
        let externalUSR = try #require(info("externalYAML() ->")["key.usr"] as? String)
        let factory = try info("effectfulConstructor() ->")
        let factoryUSR = try #require(factory["key.usr"] as? String)
        #expect(factory["key.typeusr"] as? String == "$s4Yams11ConstructorCycD")
        let factoryCall = try info("effectfulConstructor())")
        #expect(factoryCall["key.typeusr"] as? String == "$s4Yams11ConstructorCycD")
        let load = try info("load(yaml: externalYAML(), .default, effectfulConstructor())")
        #expect(load["key.usr"] as? String ==
            "s:4Yams4load4yaml___ypSgSS_AA8ResolverCAA11ConstructorCAA6ParserC8EncodingOtKF")
        var rule = ExternalYamsConstructorRule()
        #expect(rule.validate(file: file, compilerArguments: args).isEmpty)
        try rule.configuration.apply(configuration: [
            "external_source_usrs": [externalUSR],
            "effectful_constructor_usrs": [factoryUSR],
        ])
        let findings = rule.validate(file: file, compilerArguments: args)
        #expect(findings.map(\.location.line) == [17])
        #expect(rule.validate(file: file, compilerArguments: []).isEmpty)
    }
    #endif
}

private final class YamsTestBundleMarker: NSObject {}

private struct YamsModulePaths: Equatable {
    let moduleDir: URL
    let cyamlDir: URL

    static func ancestorURLs(startingAt start: URL) -> [URL] {
        var current = start.standardizedFileURL.resolvingSymlinksInPath()
        var ancestors: [URL] = []
        var seen = Set<String>()
        while seen.insert(current.path).inserted {
            ancestors.append(current)
            if current.path == "/" { break }
            let parent = current.deletingLastPathComponent().standardizedFileURL
            guard parent.path.count < current.path.count else { break }
            current = parent
        }
        return ancestors
    }

    static func resolve(startingAt starts: [URL], environment: [String: String]) -> Self? {
        let manager = FileManager.default
        let ancestors = starts.flatMap(ancestorURLs(startingAt:))
        func resolveDir(override: String, suffix: String, marker: String) -> URL? {
            let candidates: [URL]
            if let value = environment[override] {
                candidates = [URL(fileURLWithPath: value, isDirectory: true)]
            } else {
                candidates = ancestors.map { $0.appending(path: suffix, directoryHint: .isDirectory) }
            }
            return candidates.map { $0.standardizedFileURL.resolvingSymlinksInPath() }.first {
                manager.fileExists(atPath: $0.appending(path: marker).path)
            }
        }
        guard let moduleDir = resolveDir(override: "SWIFTLINT_TEST_YAMS_MODULE_DIR", suffix: "Modules",
                                         marker: "Yams.swiftmodule"),
              let cyamlDir = resolveDir(override: "SWIFTLINT_TEST_YAMS_CYAML_DIR",
                                        suffix: "checkouts/Yams/Sources/CYaml/include",
                                        marker: "module.modulemap") else { return nil }
        return Self(moduleDir: moduleDir, cyamlDir: cyamlDir)
    }
}
