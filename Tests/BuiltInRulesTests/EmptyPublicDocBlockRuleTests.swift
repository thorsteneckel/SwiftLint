import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct EmptyPublicDocBlockRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksIndependentPublicDeclarationsAndReadsExternalDocCPages() throws {
        let path = URL.cwd.appending(path: "Docs.swift")
        let page = URL.cwd.appending(path: "external.json")
        let code = """
            public protocol Worker {
                /// Performs the work.
                func work()
            }
            public struct Client: Worker {
                /** */
                public func work() {}
            }
            /** */
            public func external() {}
            /** */
            public func report() {}
            """
        let data = #"""
            {"metadata":{"externalID":"s:4Docs8externalyyF"},
             "abstract":[{"type":"text","text":"Externally documented."}],
             "primaryContentSections":[{"kind":"declarations"}]}
            """#
        try code.write(to: path, atomically: true, encoding: .utf8)
        try data.write(to: page, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path))
        var args = [path.filepath, "-module-name", "Docs"]
        let sdk = sdkPath()
        if !sdk.isEmpty {
            args += ["-sdk", sdk]
        }
        let rule = try EmptyPublicDocBlockRule(configuration: ["external_symbol_pages": [page.filepath]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [12])
        #expect(EmptyPublicDocBlockRule().validate(file: file, compilerArguments: args)
            .compactMap(\.location.line) == [10, 12])
    }
}
