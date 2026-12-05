import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct DocCSummaryPunctuationRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksRenderedPublicAbstractsWithProjectEndings() throws {
        let code = """
            /// Returns [the guide](https://example.test/guide.)
            public func guide() {}
            /// Returns **the value.**
            public func value() {}
            /** Returns the
             * selected `item`
             */
            public func item() {}
            /// `Item.init()`
            public func initializer() {}
            /// 是否就绪？
            public func ready() {}
            struct Internal {
                /// Returns a detail
                public func detail() {}
            }
            """
        let path = URL.cwd.appending(path: "Docs.swift")
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path))
        var args = [path.filepath, "-module-name", "Docs"]
        let sdk = sdkPath()
        if !sdk.isEmpty {
            args += ["-sdk", sdk]
        }
        let rule = try DocCSummaryPunctuationRule(configuration: ["allowed_endings": [".", "？"]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [2, 8])
        let defaults = DocCSummaryPunctuationRule().validate(file: file, compilerArguments: args)
        #expect(defaults.compactMap(\.location.line) == [2, 8, 12])
        #expect(defaults.allSatisfy { $0.reason == #"End the public documentation summary with one of ".""# })
    }
}
