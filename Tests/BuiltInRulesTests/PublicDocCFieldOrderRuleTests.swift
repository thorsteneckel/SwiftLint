import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct PublicDocCFieldOrderRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesGroupedParametersAndConfigurableOrder() throws {
        let path = URL.cwd.appending(path: "Docs.swift")
        let code = """
            /// Calculates a total.
            ///
            /// - Throws: An error.
            /// - Parameters:
            ///   - number: An input.
            /// - Returns: The total.
            public func total(_ number: Int) throws -> Int { number }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path))
        var args = [path.filepath, "-module-name", "Docs"]
        let sdk = sdkPath()
        if !sdk.isEmpty {
            args += ["-sdk", sdk]
        }
        let configured = try PublicDocCFieldOrderRule(configuration: ["order": ["throws", "parameters", "returns"]])
        #expect(configured.validate(file: file, compilerArguments: args).isEmpty)
        let findings = PublicDocCFieldOrderRule().validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [5])
        #expect(throws: SwiftLintCore.Issue.self) {
            _ = try PublicDocCFieldOrderRule(configuration: ["order": ["throws", "throws", "parameters"]])
        }
    }
}
