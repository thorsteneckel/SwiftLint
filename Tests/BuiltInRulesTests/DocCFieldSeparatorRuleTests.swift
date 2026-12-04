import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct DocCFieldSeparatorRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesTheFieldAndRetainsOtherDocumentation() throws {
        let path = URL.cwd.appending(path: "Docs.swift")
        let code = """
            /// Summary.
            ///
            /// - Parameter x: Input.
            /// - Returns — The count.
            /// - Throws - An error.
            public func count(_ x: Int) throws -> Int { x }
            /// Summary.
            ///
            /// - Parameters
            ///   - x: Input.
            public func use(_ x: Int) {}
            /// Summary.
            ///
            /// - Parameter missing — Other value.
            /// - Returns the value.
            public func other(_ x: Int) -> Int { x }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        #expect(DocCFieldSeparatorRule().validate(file: file, compilerArguments: args).compactMap(\.location.line)
            == [4, 5, 9])
    }
}
