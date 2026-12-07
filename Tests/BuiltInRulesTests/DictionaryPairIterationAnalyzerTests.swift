import Foundation
import SourceKittenFramework
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules
@testable import SwiftLintCore
@testable import SwiftLintFramework

@Suite(.rulesRegistered)
struct DictionaryPairIterationAnalyzerTests {
    @Test
    func missingCompilerArgumentsProducesNoViolation() {
        let file = SwiftLintFile(contents: "func f(_ d: [Int: Int]) { for (k, v) in zip(d.keys, d.values) {} }")
        #expect(PreferDictionaryPairIterationAnalyzerRule().validate(file: file, compilerArguments: []).isEmpty)
    }

    // Keep individual and combined checks on the same compiler-backed fixture.
    // swiftlint:disable function_body_length
    @Test(.temporaryDirectory, .sourceKitRequestsWithoutRule)
    func lintAndAnalyzeUseComplementaryCoverage() throws {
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
            "prefer_dictionary_pair_iteration",
            "prefer_dictionary_pair_iteration_analyzer",
        ]))
        func violations(arguments: [String]) -> [StyleViolation] {
            let storage = RuleStorage()
            return Linter(file: file, configuration: configuration, compilerArguments: arguments)
                .collect(into: storage).styleViolations(using: storage)
        }
        let lint = violations(arguments: [])
        let analyze = violations(arguments: ["-sdk", sdkPath(), path.path])
        #expect(lint.count == 2)
        #expect(analyze.count == 2)
        let combined = try DictionaryPairIterationCombined.validate(
            file: file, configuration: configuration, compilerArguments: ["-sdk", sdkPath(), path.path]
        )
        #expect(combined.unfiltered.count == 4)
        #expect(combined.violations.count == 2)
        #expect(combined.violations.compactMap(\.location.line).sorted() == [3, 4])
        let afterBaseline = try DictionaryPairIterationCombined.validate(
            file: file, configuration: configuration, compilerArguments: ["-sdk", sdkPath(), path.path],
            baseline: Baseline(violations: lint)
        )
        #expect(afterBaseline.violations.count == 2)
        #expect(afterBaseline.violations.allSatisfy {
            $0.ruleIdentifier == "prefer_dictionary_pair_iteration_analyzer"
        })
        let analyzerBaseline = try DictionaryPairIterationCombined.validate(
            file: file, configuration: configuration, compilerArguments: ["-sdk", sdkPath(), path.path],
            baseline: Baseline(violations: analyze)
        )
        #expect(analyzerBaseline.violations.count == 2)
        #expect(analyzerBaseline.violations.allSatisfy {
            $0.ruleIdentifier == "prefer_dictionary_pair_iteration"
        })
        let analyzerOnly = Configuration(rulesMode: .onlyConfiguration(["prefer_dictionary_pair_iteration_analyzer"]))
        let only = try DictionaryPairIterationCombined.validate(
            file: file, configuration: analyzerOnly, compilerArguments: ["-sdk", sdkPath(), path.path]
        )
        #expect(only.violations.count == 2)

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
        let disabledCombined = try DictionaryPairIterationCombined.validate(
            file: disabledFile, configuration: configuration, compilerArguments: ["-sdk", sdkPath(), disabledPath.path]
        )
        #expect(disabledCombined.violations.count == 1)
        #expect(disabledCombined.violations.first?.ruleIdentifier == "prefer_dictionary_pair_iteration_analyzer")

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

    // swiftlint:enable function_body_length
    @Test(.temporaryDirectory, .sourceKitRequestsWithoutRule)
    func combinedCheckKeepsSeparateCallsOnSameLine() throws {
        // Keep both calls on the same line to verify that line numbers are insufficient.
        // swiftlint:disable:next line_length
        let source = "func f(_ d: [Int: Int]) { for (k,v) in Swift.zip(d.keys,d.values) { print(k,v) }; for (k,v) in Swift.zip(d.keys,d.values) { print(k,v) } }"
        let path = URL.cwd.appending(path: "SameLinePairs.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let configuration = Configuration(rulesMode: .onlyConfiguration([
            "prefer_dictionary_pair_iteration",
            "prefer_dictionary_pair_iteration_analyzer",
        ]))
        let result = try DictionaryPairIterationCombined.validate(
            file: file, configuration: configuration, compilerArguments: ["-sdk", sdkPath(), path.path]
        )
        #expect(result.unfiltered.count == 4)
        #expect(result.violations.count == 2)
        #expect(Set(result.violations.compactMap(\.location.character)).count == 2)
    }

    @Test(.temporaryDirectory, .sourceKitRequestsWithoutRule)
    func combinedSeverityAndDisableAccounting() throws {
        let source = """
            // swiftlint:disable:next prefer_dictionary_pair_iteration
            let unrelated = 0
            func f(_ d: [Int: Int]) { for (k, v) in Swift.zip(d.keys, d.values) { print(k, v) } }
            """
        let path = URL.cwd.appending(path: "CombinedSeverity.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        var analyzer = PreferDictionaryPairIterationAnalyzerRule()
        try analyzer.configuration.apply(configuration: "error")
        let wrapped: [ConfigurationRuleWrapper] = [
            (PreferDictionaryPairIterationRule(), false),
            (analyzer, false),
            (SuperfluousDisableCommandRule(), false),
        ]
        let mode = Configuration.RulesMode.onlyConfiguration([
            "prefer_dictionary_pair_iteration",
            "prefer_dictionary_pair_iteration_analyzer",
            "superfluous_disable_command",
        ])
        let arguments = ["-sdk", sdkPath(), path.path]
        let config = Configuration(rulesMode: mode, allRulesWrapped: wrapped)
        let findings = try DictionaryPairIterationCombined.validate(
            file: file, configuration: config, compilerArguments: arguments
        ).violations
        #expect(findings.filter { $0.ruleIdentifier == "superfluous_disable_command" }.count == 1)
        let analyzerFindings = findings.filter { $0.ruleIdentifier == "prefer_dictionary_pair_iteration_analyzer" }
        #expect(analyzerFindings.count == 1)
        #expect(analyzerFindings.allSatisfy { $0.severity == .error })
        let strict = Configuration(rulesMode: mode, allRulesWrapped: wrapped, strict: true)
        let strictFindings = try DictionaryPairIterationCombined.validate(
            file: file, configuration: strict, compilerArguments: arguments
        ).violations
        #expect(strictFindings.allSatisfy { $0.severity == .error })
        let lenient = Configuration(rulesMode: mode, allRulesWrapped: wrapped, lenient: true)
        let lenientFindings = try DictionaryPairIterationCombined.validate(
            file: file, configuration: lenient, compilerArguments: arguments
        ).violations
        #expect(lenientFindings.allSatisfy { $0.severity == .warning })
        let conflict = Configuration(rulesMode: mode, allRulesWrapped: wrapped, strict: true, lenient: true)
        #expect(throws: DictionaryPairIterationCombined.Failure.self) {
            try DictionaryPairIterationCombined.validate(
                file: file, configuration: conflict, compilerArguments: arguments
            )
        }
        #expect(throws: DictionaryPairIterationCombined.Failure.self) {
            try DictionaryPairIterationCombined.validate(file: file, configuration: config, compilerArguments: [])
        }
        let virtual = SwiftLintFile(contents: source)
        #expect(throws: DictionaryPairIterationCombined.Failure.self) {
            try DictionaryPairIterationCombined.validate(
                file: virtual, configuration: config, compilerArguments: arguments
            )
        }
        try (source + "\n// changed\n").write(to: path, atomically: true, encoding: .utf8)
        #expect(throws: DictionaryPairIterationCombined.Failure.self) {
            try DictionaryPairIterationCombined.validate(file: file, configuration: config,
                                                         compilerArguments: arguments)
        }
    }

    @Test(.temporaryDirectory, .sourceKitRequestsWithoutRule)
    func conditionalImportAndShadowingUseResolvedSymbol() throws {
        // Preserve the compiler-resolution fixture and its source locations.
        // swiftlint:disable line_length
        let source = """
            #if os(macOS)
            import func Swift.zip
            #endif
            func standard(_ d: [Int: Int]) {
                for (key, value) in zip(d.keys, d.values) { print(key, value) }
            }
            func shadow(_ d: [Int: Int]) {
                func zip(_ keys: Dictionary<Int, Int>.Keys, _ values: Dictionary<Int, Int>.Values) -> [(Int, Int)] { [] }
                for (key, value) in zip(d.keys, d.values) { print(key, value) }
            }
            """
        // swiftlint:enable line_length
        let path = URL.cwd.appending(path: "ConditionalZip.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let arguments = ["-sdk", sdkPath(), path.path]
        let findings = PreferDictionaryPairIterationAnalyzerRule().validate(file: file, compilerArguments: arguments)
        #expect(findings.compactMap(\.location.line) == [5])
    }

    @Test(.temporaryDirectory, .sourceKitRequestsWithoutRule)
    func qualifiedCallsRespectSyntaxCoverageAndShadowing() throws {
        let source = """
            func standard(_ d: Dictionary<Int, Int>) {
                for (key, value) in Swift.zip(d.keys, d.values) { print(key, value) }
            }
            """
        let path = URL.cwd.appending(path: "QualifiedZip.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let findings = PreferDictionaryPairIterationAnalyzerRule().validate(
            file: file, compilerArguments: ["-sdk", sdkPath(), path.path]
        )
        #expect(findings.compactMap(\.location.line) == [2])

        let shadow = """
            struct Swift {
                static func zip(_ keys: Dictionary<Int, Int>.Keys, _ values: Dictionary<Int, Int>.Values)
                    -> [(Int, Int)] { [] }
            }
            func shadow(_ d: Dictionary<Int, Int>) {
                for (key, value) in Swift.zip(d.keys, d.values) { print(key, value) }
            }
            """
        let shadowPath = URL.cwd.appending(path: "ShadowedSwiftZip.swift")
        try shadow.write(to: shadowPath, atomically: true, encoding: .utf8)
        let shadowFile = try #require(SwiftLintFile(path: shadowPath, isTestFile: true))
        let shadowFindings = PreferDictionaryPairIterationAnalyzerRule().validate(
            file: shadowFile, compilerArguments: ["-sdk", sdkPath(), shadowPath.path]
        )
        #expect(shadowFindings.isEmpty)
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
        compiler.arguments = [
            "swiftc",
            "-module-cache-path",
            cache,
            "-emit-module",
            "-module-name",
            "ForeignZip",
            moduleSource.path,
            "-emit-module-path",
            directory.appending(path: "ForeignZip.swiftmodule").path,
        ]
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)

        let typechecker = Process()
        typechecker.executableURL = URL(filePath: "/usr/bin/xcrun")
        typechecker.arguments = [
            "swiftc",
            "-typecheck",
            "-module-cache-path",
            cache,
            "-I",
            directory.path,
            clientSource.path,
        ]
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
