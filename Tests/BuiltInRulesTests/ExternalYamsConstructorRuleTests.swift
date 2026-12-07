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
                _ = try Yams.load(yaml: externalYAML(), .default, scalarConstructor())
                _ = try Yams.load(yaml: externalYAML(), .default, overwrittenConstructor())
                _ = try Yams.load(yaml: externalYAML(), .default, wrappedConstructor())
            }
            func scalarConstructor() -> Constructor {
                var map = Constructor.defaultScalarMap
                map["!Action"] = { $0.string }
                return Constructor(map)
            }
            func overwrittenConstructor() -> Constructor {
                var map = Constructor.defaultScalarMap
                map["!Action"] = { action($0.string) }
                map["!Action"] = { $0.string }
                return Constructor(map)
            }
            @propertyWrapper struct DiscardingMap {
                var wrappedValue: Constructor.ScalarMap {
                    get { Constructor.defaultScalarMap }
                    set {}
                }
                init(wrappedValue: Constructor.ScalarMap) {}
            }
            func wrappedConstructor() -> Constructor {
                @DiscardingMap var map = Constructor.defaultScalarMap
                map["!Action"] = { action($0.string) }
                return Constructor(map)
            }
            """
    }

    @Test
    func checksConfiguredSourceAndEffectfulConstructor() throws {
        let starts = [
            Bundle.main.executableURL,
            Bundle(for: YamsTestBundleMarker.self).bundleURL,
            CommandLine.arguments.first.map { URL(fileURLWithPath: $0) },
        ].compactMap(\.self)
        let paths = try #require(
            YamsModulePaths.resolve(startingAt: starts, environment: ProcessInfo.processInfo.environment),
            "Yams.swiftmodule or CYaml module.modulemap not found. Set the SWIFTLINT_TEST_YAMS_* directory overrides."
        )
        let source = fixtureSource
        let path = URL.cwd.appending(path: "YamsFixture.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = compilerArguments(module: "RuleFixture", paths: paths, path: path)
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
        let constructor = SourceKittenDictionary(try info("Constructor(map)"))
        #expect(constructor.secondarySymbols.contains {
            $0.moduleName == "Yams" && ($0.value["key.name"] as? String) == "init(_:_:_:)"
        })
        var rule = ExternalYamsConstructorRule()
        #expect(rule.validate(file: file, compilerArguments: args).isEmpty)
        let sinkUSR = try #require(info("action(_ value:")["key.usr"] as? String)
        let scalarUSR = try #require(info("scalarConstructor() ->")["key.usr"] as? String)
        let overwrittenUSR = try #require(info("overwrittenConstructor() ->")["key.usr"] as? String)
        let wrappedUSR = try #require(info("wrappedConstructor() ->")["key.usr"] as? String)
        try rule.configuration.apply(configuration: [
            "external_source_usrs": [externalUSR],
            "effectful_constructor_usrs": [factoryUSR, scalarUSR, overwrittenUSR, wrappedUSR],
            "effect_sink_usrs": [sinkUSR],
            "effectful_tags": ["!Action"],
        ])
        let findings = rule.validate(file: file, compilerArguments: args)
        #expect(findings.map(\.location.line) == [17])
        try checkWrongScope(file: file, args: args, externalUSR: externalUSR, factoryUSR: factoryUSR, sinkUSR: sinkUSR)
        #expect(rule.validate(file: file, compilerArguments: []).isEmpty)
    }

    @Test
    func rejectsForeignInitializerThatDiscardsMap() throws {
        let starts = [
            Bundle.main.executableURL,
            Bundle(for: YamsTestBundleMarker.self).bundleURL,
            CommandLine.arguments.first.map { URL(fileURLWithPath: $0) },
        ].compactMap(\.self)
        let paths = try #require(
            YamsModulePaths.resolve(startingAt: starts, environment: ProcessInfo.processInfo.environment)
        )
        let source = fixtureSource + """

            extension Constructor {
                convenience init(_ ignored: Constructor.ScalarMap) { self.init() }
            }
            """
        let path = URL.cwd.appending(path: "ForeignYamsInitializer.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let args = compilerArguments(module: "ForeignYamsInitializer", paths: paths, path: path)
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck"] + args
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)
        func info(_ needle: String) throws -> [String: any SourceKitRepresentable] {
            let range = try #require(source.range(of: needle))
            return try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: args
            ).sendIfNotDisabled()
        }
        let selected = SourceKittenDictionary(try info("Constructor(map)"))
        #expect(selected.secondarySymbols.contains {
            $0.moduleName == "ForeignYamsInitializer" && ($0.value["key.name"] as? String) == "init(_:)"
        })
        let rule = try ExternalYamsConstructorRule(configuration: [
            "external_source_usrs": [try #require(info("externalYAML() ->")["key.usr"] as? String)],
            "effectful_constructor_usrs": [try #require(info("effectfulConstructor() ->")["key.usr"] as? String)],
            "effect_sink_usrs": [try #require(info("action(_ value:")["key.usr"] as? String)],
            "effectful_tags": ["!Action"],
        ])
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        #expect(rule.validate(file: file, compilerArguments: args).isEmpty)
    }

    private func compilerArguments(module: String, paths: YamsModulePaths, path: URL) -> [String] {
        [
            "-module-name",
            module,
            "-sdk",
            sdkPath(),
            "-I",
            paths.moduleDir.path,
            "-I",
            paths.cyamlDir.path,
            "-module-cache-path",
            URL.cwd.appending(path: "ModuleCache").filepath,
            path.filepath,
        ]
    }

    private func checkWrongScope(
        file: SwiftLintFile, args: [String], externalUSR: String, factoryUSR: String, sinkUSR: String
    ) throws {
        var wrongTag = ExternalYamsConstructorRule()
        try wrongTag.configuration.apply(configuration: [
            "external_source_usrs": [externalUSR],
            "effectful_constructor_usrs": [factoryUSR],
            "effect_sink_usrs": [sinkUSR],
            "effectful_tags": ["!Other"],
        ])
        #expect(wrongTag.validate(file: file, compilerArguments: args).isEmpty)
        var wrongSink = ExternalYamsConstructorRule()
        try wrongSink.configuration.apply(configuration: [
            "external_source_usrs": [externalUSR],
            "effectful_constructor_usrs": [factoryUSR],
            "effect_sink_usrs": ["unrelated"],
            "effectful_tags": ["!Action"],
        ])
        #expect(wrongSink.validate(file: file, compilerArguments: args).isEmpty)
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
            if current.path == "/" {
                break
            }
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
