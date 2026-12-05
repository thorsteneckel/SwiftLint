import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct DocCIndentedSectionHeadingRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesTheTopLevelMarkdownChange() throws {
        let path = URL.cwd.appending(path: "Docs.swift")
        let code = """
            /// Returns an item.
            ///
            ///     ## Discussion
            ///
            /// The item is cached.
            public func item() {}
            /// Example of Markdown.
            ///
            ///     ## Discussion
            public struct Sample {}
            /// A document.
            ///
            /// - Fields
            ///
            ///       ## Discussion
            public struct Fields {}
            /**
             Returns another item.

                 ## Discussion

             The item is cached.
             */
            public struct Cache {}
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = try DocCIndentedSectionHeadingRule(configuration: ["expected_sections": ["Discussion"]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [3, 20])
    }
}
