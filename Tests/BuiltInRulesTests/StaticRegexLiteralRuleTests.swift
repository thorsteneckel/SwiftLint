import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct StaticRegexLiteralRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func preservesErasedOutputAndTypedCaptures() throws {
        let path = URL.cwd.appending(path: "Expressions.swift")
        let code = """
            @available(macOS 13, *)
            func patterns(_ input: String) throws {
                let erased = try Regex("a+")
                let pair = try Regex("(a+)", as: (Substring, Substring).self)
                let incompatible = try Regex("(a+)", as: Substring.self)
                let dynamic = try Regex(input)
                let optional = try? Regex("a+")
                _ = (erased, pair, incompatible, dynamic, optional)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let findings = StaticRegexLiteralRule().validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [3, 4])
        #expect(findings.first?.reason.contains("AnyRegexOutput") == true)
    }
}
