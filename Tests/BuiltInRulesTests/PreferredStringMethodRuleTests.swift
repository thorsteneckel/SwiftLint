import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct PreferredStringMethodRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksTheReceiverEvenForAnInheritedProtocolExtension() throws {
        let path = URL.cwd.appending(path: "Names.swift")
        let code = """
            extension StringProtocol {
                func hasStart(_ text: String) -> Bool { hasPrefix(text) }
                func starts(with text: String) -> Bool { hasPrefix(text) }
            }
            func inspect(_ value: String, _ slice: Substring) {
                _ = value.hasStart("abc")
                _ = slice.hasStart("abc")
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let pair = [
            "receiver": "Swift.String",
            "original": "App.StringProtocol.hasStart(_:)",
            "preferred": "App.StringProtocol.starts(with:)",
        ]
        let rule = try PreferredStringMethodRule(configuration: ["method_pairs": [pair]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [6])
        #expect(PreferredStringMethodRule().validate(file: file, compilerArguments: args).isEmpty)
    }

    @Test
    func rejectsOverlappingAliasContracts() throws {
        let pair = ["receiver": "Swift.String", "original": "App.S.old(_:)", "preferred": "App.S.new(_:)"]
        let selected = pair.merging(["original_usr": "specific"]) { _, rhs in rhs }
        #expect(try StringMethodPairs(fromAny: [selected], context: "test").pairs.count == 1)
        #expect(throws: Issue.self) { try StringMethodPairs(fromAny: [selected, pair], context: "test") }
        #expect(throws: Issue.self) { try StringMethodPairs(fromAny: [pair, selected], context: "test") }
        #expect(throws: Issue.self) {
            try StringMethodPairs(fromAny: [pair.merging(["receiver": "App.Text"]) { _, rhs in rhs }], context: "test")
        }
    }
}
