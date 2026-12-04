import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct DocCOuterWhitespaceRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesTheRenderedSummaryAndPreservesMarkdown() throws {
        let path = URL.cwd.appending(path: "Docs.swift")
        let code = """
            ///  Reads the value.
            public func read() {}
            /** Returns the result.   */
            public func result() {}
            ///     let sample = 1
            public func example() {}
            ///  A heading:
            /// - one item
            public func items() {}
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let findings = DocCOuterWhitespaceRule().validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [1, 3])
    }
}
