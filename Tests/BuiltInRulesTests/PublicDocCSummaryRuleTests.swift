import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct PublicDocCSummaryRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksThePublicAbstractRenderedByTheCompiler() throws {
        let source = #"""
            /// - Parameter input: The original.
            public func read(_ input: Int) -> Int { input }
            /** Returns the result.
             *
             * - Returns: The result.
             */
            public func next() -> Int { 1 }
            struct InternalOwner {
                /// - Returns: A private implementation detail.
                public func helper() -> Int { 1 }
            }
            public struct Client {
                /// ## Discussion
                /// Additional information.
                public func process() {}
            }
            """#
        let path = URL.cwd.appending(path: "Docs.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        var arguments = [path.filepath, "-module-name", "Docs"]
        let sdk = sdkPath()
        if !sdk.isEmpty {
            arguments += ["-sdk", sdk]
        }
        let violations = PublicDocCSummaryRule().validate(file: file, compilerArguments: arguments)
        #expect(violations.compactMap(\.location.line) == [2, 15])
    }
}
