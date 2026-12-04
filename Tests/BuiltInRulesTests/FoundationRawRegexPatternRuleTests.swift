import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct FoundationRawRegexPatternRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func preservesFoundationEscapesAndLeavesOtherStringsAlone() throws {
        let path = URL.cwd.appending(path: "Pattern.swift")
        let code = ##"""
            import Foundation
            let pattern = try NSRegularExpression(pattern: "\\d+\\s+")
            let raw = try NSRegularExpression(pattern: #"\d+\s+"#)
            let ordinary = "\\d+\\s+"
            """##
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = FoundationRawRegexPatternRule()
        let findings = rule.validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [2])
        #expect(findings.first?.reason.hasSuffix(##"#"\d+\s+"#"##) == true)
    }
}
