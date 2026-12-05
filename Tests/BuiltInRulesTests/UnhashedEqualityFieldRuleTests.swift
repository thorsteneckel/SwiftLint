import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct UnhashedEqualityFieldRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksIndependentEqualityFieldsOnlyInTheSelectedType() throws {
        let path = URL.cwd.appending(path: "Keys.swift")
        let code = """
            enum Catalog {
                struct Key: Hashable {
                    let title: String, detail: Int, display: String
                    static func == (a: Self, b: Self) -> Bool {
                        a.title.lowercased() == b.title.lowercased() && b.detail == a.detail
                    }
                    func hash(into h: inout Hasher) { h.combine(title.lowercased()) }
                }
            }
            struct Key: Hashable {
                let detail: Int
                static func == (a: Self, b: Self) -> Bool { a.detail == b.detail }
                func hash(into h: inout Hasher) {}
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path))
        let args = ["-module-name", "API", "-sdk", sdkPath(), path.filepath]
        let rule = try UnhashedEqualityFieldRule(configuration: ["checked_types": ["API.Catalog.Key"]])
        let findings = rule.validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [3])
        #expect(findings.first?.reason.contains("`detail`") == true)
        #expect(UnhashedEqualityFieldRule().validate(file: file, compilerArguments: args).isEmpty)
    }
}
