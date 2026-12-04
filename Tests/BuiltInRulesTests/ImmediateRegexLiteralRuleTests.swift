import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ImmediateRegexLiteralRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func preservesObservableCapturesAndMatchingOverloads() throws {
        let path = URL.cwd.appending(path: "Matching.swift")
        let code = """
            @available(macOS 13, *)
            func check(_ input: String, pattern: String) throws {
                _ = try input.contains(Regex("abc"))
                _ = try input.firstMatch(of: Regex("(abc)")) != nil
                _ = try input.firstMatch(of: Regex("(abc)"))?.output
                _ = try input.wholeMatch(of: Regex("(abc)", as: (Substring, Substring).self))?.output
                _ = try input.contains(Regex("(abc)", as: Substring.self))
                _ = try? input.contains(Regex("abc"))
                _ = try input.contains(Regex(pattern))
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let findings = ImmediateRegexLiteralRule().validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [3, 4, 6])
    }
}
