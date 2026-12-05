import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct RestrictedIdentifierComponentRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksComponentsWithTheConfiguredCasePolicy() throws {
        let path = URL.cwd.appending(path: "Words.swift")
        let code = """
            public protocol Worker { func parseLegacyURL() }
            public struct Client: Worker {
                public func parseLegacyURL() {}
                func fetchLegacyData() {}
            }
            func work(_ legacyValue: Int) {
                let LEGACY_string = legacyValue
                let legacywardCount = LEGACY_string
                _ = legacywardCount
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path))
        var args = [path.filepath, "-module-name", "Words"]
        let sdk = sdkPath()
        if !sdk.isEmpty {
            args += ["-sdk", sdk]
        }
        let insensitive = try RestrictedIdentifierComponentRule(configuration: ["terms": ["legacy"]])
        #expect(insensitive.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [4, 6, 7])
        let sensitive = try RestrictedIdentifierComponentRule(configuration: [
            "terms": ["legacy"],
            "case_sensitive": true,
        ])
        #expect(sensitive.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [6])
    }
}
