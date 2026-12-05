import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct PublicSignatureSummaryRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func comparesOnlyTheRenderedAbstractWithTheActualFunction() throws {
        let path = URL.cwd.appending(path: "Docs.swift")
        let code = """
            public struct Client {
                /// `func total(_ n: Int) -> Int`.
                public func total(_ n: Int) -> Int { n }
                /// Retrieves the current number.
                ///
                /// Example: `lookup(_:)`.
                public func lookup(_ name: String) -> Int { 42 }
                /** read(_:) */
                public func read(_ data: String) -> String { data }
                /// func read(_ data: Int) -> Int
                public func parse(_ data: Int) -> Int { data }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path))
        var args = [path.filepath, "-module-name", "Docs"]
        let sdk = sdkPath()
        if !sdk.isEmpty {
            args += ["-sdk", sdk]
        }
        let violations = PublicSignatureSummaryRule().validate(file: file, compilerArguments: args)
        #expect(violations.compactMap(\.location.line) == [3, 9])
    }
}
