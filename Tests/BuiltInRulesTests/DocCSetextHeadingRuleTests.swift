import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct DocCSetextHeadingRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func distinguishesAKnownSectionFromAnIntentionalThematicBreak() throws {
        let path = URL.cwd.appending(path: "Section.swift")
        let code = """
            /// Summary.
            ///
            /// Discussion
            ///
            /// ---
            ///
            /// Body.
            public func read() {}
            /// Summary.
            ///
            /// Other
            ///
            /// ---
            public func write() {}
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = try DocCSetextHeadingRule(configuration: ["setext_sections": ["Discussion"]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [5])
    }
}
