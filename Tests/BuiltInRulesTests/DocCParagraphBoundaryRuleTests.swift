import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct DocCParagraphBoundaryRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func preservesWrappedProseAndLeavesTheLastParagraphAlone() throws {
        let path = URL.cwd.appending(path: "Paragraph.swift")
        let code = """
            /// Reads the cache.
            /// Thread safety: Call from any queue.
            public func read() {}
            /// Reads the cache.
            ///
            /// Thread safety: Call from any queue.
            public func safe() {}
            /// Reads the cache.
            /// Returns the last available value.
            public func fetch() {}
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = try DocCParagraphBoundaryRule(configuration: ["paragraph_starts": ["Thread safety:"]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [2])
    }
}
