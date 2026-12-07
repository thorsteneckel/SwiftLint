import Foundation
import SourceKittenFramework
import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct TreeSitterEvidenceIntegrationTests {
    #if os(macOS)
    // The real validator and analyzer must share the exact same fixture and evidence.
    // swiftlint:disable function_body_length
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SWIFTLINT_TREE_SITTER_SWIFTC_ARGS"] != nil &&
                        ProcessInfo.processInfo.environment["SWIFTLINT_TREE_SITTER_VALIDATOR"] != nil))
    func validatesRealQueriesAndResolvedDeclarations() throws {
        let env = ProcessInfo.processInfo.environment
        let flags = try #require(env["SWIFTLINT_TREE_SITTER_SWIFTC_ARGS"])
        let moduleArguments = try JSONDecoder().decode([String].self, from: Data(flags.utf8))
        let validator = try #require(env["SWIFTLINT_TREE_SITTER_VALIDATOR"])
        let directory = URL.cwd
        let queries = [
            "(object) @value",
            "(missing_node)",
            "(pair missing: (string))",
            "[(object) (object)]",
            "[(object) @value (object) @value]",
            "[(object) @left (object) @right]",
        ]
        let queryFiles = try queries.enumerated().map { index, query in
            let path = directory.appending(path: "query-\(index).scm")
            try query.write(to: path, atomically: true, encoding: .utf8)
            return path
        }
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: validator)
        process.arguments = queryFiles.map(\.path)
        process.standardOutput = output
        try process.run()
        let evidenceData = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        let evidence = try JSONDecoder().decode(TreeSitterEvidence.self, from: evidenceData)
        #expect(evidence.grammarABI == 14)
        #expect(evidence.entries.map(\.outcome) == ["valid", "node_type", "field", "valid", "valid", "valid"])
        let evidencePath = directory.appending(path: "evidence.json")
        try evidenceData.write(to: evidencePath)

        // Long lines preserve the exact Swift source positions under test.
        // swiftlint:disable line_length
        let source = #"""
            import Foundation
            import SwiftTreeSitter
            import TreeSitterJSON
            func realQueries() throws {
                _ = try Query(language: Language(language: tree_sitter_json()), data: Data("(object) @value".utf8))
                let café = 1; _ = try Query(language: Language(language: tree_sitter_json()), data: Data("(missing_node)".utf8))
                _ = try Query(language: Language(language: tree_sitter_json()), data: Data("(pair missing: (string))".utf8))
                _ = try Query(language: Language(language: tree_sitter_json()), data: Data("[(object) (object)]".utf8)) // plain
                _ = try Query(language: Language(language: tree_sitter_json()), data: Data("[(object)\u{20}(object)]".utf8)) // escaped
                _ = try Query(language: Language(language: tree_sitter_json()), data: Data(#"[(object) (object)]"#.utf8)) // raw
                let déjà = 1; _ = try Query(language: Language(language: tree_sitter_json()), data: Data("[(object) (object)]".utf8)) // unicode
                _ = try Query(language: Language(language: tree_sitter_json()), data: Data("[(object) @value (object) @value]".utf8)) // equal
                _ = try Query(language: Language(language: tree_sitter_json()), data: Data("[(object) @left (object) @right]".utf8)) // different
            }
            func foreignQuery() {
                struct Language { init(language: OpaquePointer) {} }
                struct Query { init(language: Language, data: Data) {} }
                _ = Query(language: Language(language: tree_sitter_json()), data: Data("(missing_node)".utf8))
            }
            """#
        // swiftlint:enable line_length
        let path = directory.appending(path: "TreeSitterProbe.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let arguments = moduleArguments + [
            "-module-name",
            "TreeSitterProbe",
            "-module-cache-path",
            directory.appending(path: "ModuleCache").filepath,
            path.filepath,
        ]
        let compiler = Process()
        compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck"] + arguments
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)

        func symbols(_ needle: String) throws -> [SourceKittenDictionary] {
            let range = try #require(source.range(of: needle))
            let response = try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: arguments
            ).sendIfNotDisabled()
            let primary = SourceKittenDictionary(response)
            return [primary] + primary.secondarySymbols
        }
        func initializer(_ needle: String, modules: Set<String>) throws -> String {
            let matches = try symbols(needle).filter { symbol in
                guard let module = symbol.moduleName?.split(separator: ".").first else { return false }
                return modules.contains(String(module)) &&
                    (symbol.value["key.name"] as? String)?.hasPrefix("init(") == true
            }
            let usrs = Set(matches.compactMap { $0.value["key.usr"] as? String })
            return try #require(usrs.count == 1 ? usrs.first : nil)
        }
        let factorySymbols = try symbols("tree_sitter_json()")
        let factoryUSRs = Set(factorySymbols.compactMap { $0.value["key.usr"] as? String })
        let factory = try #require(factoryUSRs.count == 1 ? factoryUSRs.first : nil)
        let configuration: [String: Any] = [
            "evidence_path": evidencePath.filepath,
            "grammar": "tree-sitter-json",
            "grammar_revision": "ee35a6ebefcef0c5c416c0d1ccec7370cfca5a24",
            "runtime_revision": "da6fe9beb4f7f67beb75914ca8e0d48ae48d6406",
            "grammar_abi": 14,
            "query_initializer_usr": try initializer("Query(language:", modules: ["SwiftTreeSitter"]),
            "language_initializer_usr": try initializer("Language(language:", modules: ["SwiftTreeSitter"]),
            "grammar_factory_usr": factory,
            "data_initializer_usr": try initializer("Data(\"(object)", modules: ["Foundation", "FoundationEssentials"]),
        ]
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let findings = try TreeSitterQueryEvidenceRule(configuration: configuration)
            .validate(file: file, compilerArguments: arguments)
        let nodeRange = try #require(source.range(of: "missing_node"))
        let fieldRange = try #require(source.range(of: "missing: (string)"))
        var expected = [nodeRange, fieldRange].map {
            Location(file: file, byteOffset: ByteCount(source[..<$0.lowerBound].utf8.count))
        }
        for marker in ["// plain", "// escaped", "// raw", "// unicode", "// equal"] {
            let line = try #require(source.components(separatedBy: "\n").first { $0.contains(marker) })
            let lineRange = try #require(source.range(of: line))
            let repeated = try #require(line.range(of: "(object)", options: .backwards))
            let byteOffset = source[..<lineRange.lowerBound].utf8.count + line[..<repeated.lowerBound].utf8.count
            expected.append(Location(file: file, byteOffset: ByteCount(byteOffset)))
        }
        #expect(findings.map(\.location) == expected)
    }
    // swiftlint:enable function_body_length
    #endif
}
