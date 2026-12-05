import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct RedundantGlobResultSortRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksTheWrappersResultAndTheFlags() throws {
        let path = URL.cwd.appending(path: "Glob.swift")
        let code = """
            enum Files { static func matches(_ pattern: String, flags: Int32) -> [String] { [pattern] } }
            enum Paths {
                static func glob(_ pattern: String) -> [String] { Files.matches(pattern, flags: 0).sorted() }
                static func raw(_ pattern: String) -> [String] { Files.matches(pattern, flags: 0) }
                static func other(_ pattern: String) -> [String] { Files.matches(pattern, flags: 1).sorted() }
            }
            let first = Paths.glob("*").sorted()
            let raw = Paths.raw("*").sorted()
            let other = Paths.other("*").sorted()
            let combined = (Paths.glob("*") + Paths.glob("a*")).sorted()
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let source = "Fixture.Files.matches(_:flags:)"
        let names = ["glob", "raw", "other"].map { ("Fixture.Paths.\($0)(_:)", source) }
        let rules = Dictionary(uniqueKeysWithValues: names)
        let rule = try RedundantGlobResultSortRule(configuration: ["glob_sources": rules])
        let sdk = sdkPath()
        let args = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [7])
        #expect(RedundantGlobResultSortRule().validate(file: file, compilerArguments: args).isEmpty)
    }
}
