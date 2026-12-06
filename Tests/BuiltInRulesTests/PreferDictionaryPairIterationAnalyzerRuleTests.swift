import Foundation
import SourceKittenFramework
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules
@testable import SwiftLintCore
@testable import SwiftLintFramework

@Suite(.rulesRegistered)
struct PreferDictionaryPairIterationAnalyzerRuleTests {
    @Test
    func missingCompilerArgumentsProducesNoViolation() {
        let file = SwiftLintFile(contents: "func f(_ d: [Int: Int]) { for (k, v) in zip(d.keys, d.values) {} }")
        #expect(PreferDictionaryPairIterationAnalyzerRule().validate(file: file, compilerArguments: []).isEmpty)
    }

    @Test(.temporaryDirectory, .sourceKitRequestsWithoutRule)
    func lintAndAnalyzeRunIndependently() throws {
        let source = """
            import func Swift.zip
            func f(_ d: [Int: Int]) {
                for (key, value) in Swift.zip(d.keys, d.values) { print(key, value) }
                for (key, value) in zip(d.keys, d.values) { print(key, value) }
            }
            """
        let path = URL.cwd.appending(path: "DictionaryPairs.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let configuration = Configuration(rulesMode: .onlyConfiguration([
            "prefer_dictionary_pair_iteration", "prefer_dictionary_pair_iteration_analyzer",
        ]))
        func violations(arguments: [String]) -> [StyleViolation] {
            let storage = RuleStorage()
            return Linter(file: file, configuration: configuration, compilerArguments: arguments)
                .collect(into: storage).styleViolations(using: storage)
        }
        let lint = violations(arguments: [])
        let analyze = violations(arguments: ["-sdk", sdkPath(), path.path])
        let combined = lint + analyze
        #expect(lint.count == 2)
        #expect(analyze.count == 2)
        #expect(combined.count == 4)
        #expect(combined.compactMap(\.location.line).sorted() == [3, 3, 4, 4])

        let disabledSource = """
            import func Swift.zip
            func f(_ d: [Int: Int]) {
                // swiftlint:disable:next prefer_dictionary_pair_iteration
                for (key, value) in zip(d.keys, d.values) { print(key, value) }
            }
            """
        let disabledPath = URL.cwd.appending(path: "DisabledDictionaryPairs.swift")
        try disabledSource.write(to: disabledPath, atomically: true, encoding: .utf8)
        let disabledFile = try #require(SwiftLintFile(path: disabledPath, isTestFile: true))
        func disabledViolations(arguments: [String]) -> [StyleViolation] {
            let storage = RuleStorage()
            return Linter(file: disabledFile, configuration: configuration, compilerArguments: arguments)
                .collect(into: storage).styleViolations(using: storage)
        }
        #expect(disabledViolations(arguments: []).isEmpty)
        #expect(disabledViolations(arguments: ["-sdk", sdkPath(), disabledPath.path]).count == 1)

        let implicitSource = """
            func f(_ d: [Int: Int]) {
                for (key, value) in zip(d.keys, d.values) { print(key, value) }
            }
            """
        let implicitPath = URL.cwd.appending(path: "ImplicitDictionaryPairs.swift")
        try implicitSource.write(to: implicitPath, atomically: true, encoding: .utf8)
        let implicitFile = try #require(SwiftLintFile(path: implicitPath, isTestFile: true))
        func implicitViolations(arguments: [String]) -> [StyleViolation] {
            let storage = RuleStorage()
            return Linter(file: implicitFile, configuration: configuration, compilerArguments: arguments)
                .collect(into: storage).styleViolations(using: storage)
        }
        let implicitLint = implicitViolations(arguments: [])
        let implicitAnalyze = implicitViolations(arguments: ["-sdk", sdkPath(), implicitPath.path])
        #expect(implicitLint.isEmpty)
        #expect(implicitAnalyze.count == 1)
        #expect((implicitLint + implicitAnalyze).compactMap(\.location.line) == [2])
    }

    #if os(macOS)
    @Test(.temporaryDirectory, .sourceKitRequestsWithoutRule)
    func importedOverloadIsNotSwiftZip() throws {
        let directory = URL.cwd
        let moduleSource = directory.appending(path: "ForeignZip.swift")
        let clientSource = directory.appending(path: "Client.swift")
        try """
            public func zip(_ keys: Dictionary<Int, Int>.Keys, _ values: Dictionary<Int, Int>.Values) -> [(Int, Int)] {
                []
            }
            """.write(to: moduleSource, atomically: true, encoding: .utf8)
        try """
            import ForeignZip
            func foreign(_ d: [Int: Int]) {
                for (key, value) in zip(d.keys, d.values) { print(key, value) }
            }
            func standard(_ d: [String: String]) {
                for (key, value) in zip(d.keys, d.values) { print(key, value) }
            }
            """.write(to: clientSource, atomically: true, encoding: .utf8)

        let cache = directory.appending(path: "ModuleCache").path
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-module-cache-path", cache, "-emit-module", "-module-name", "ForeignZip", moduleSource.path,
                              "-emit-module-path", directory.appending(path: "ForeignZip.swiftmodule").path]
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)

        let typechecker = Process()
        typechecker.executableURL = URL(filePath: "/usr/bin/xcrun")
        typechecker.arguments = ["swiftc", "-typecheck", "-module-cache-path", cache,
                                 "-I", directory.path, clientSource.path]
        try typechecker.run()
        typechecker.waitUntilExit()
        try #require(typechecker.terminationStatus == 0)

        let file = try #require(SwiftLintFile(path: clientSource, isTestFile: true))
        let violations = PreferDictionaryPairIterationAnalyzerRule().validate(
            file: file, compilerArguments: ["-module-cache-path", cache, "-I", directory.path, clientSource.path]
        )
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 6)
    }
    #endif
}
