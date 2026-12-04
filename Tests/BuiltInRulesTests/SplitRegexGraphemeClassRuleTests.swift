import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct SplitRegexGraphemeClassRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesTheDialectAndReportsTheScalarSequence() throws {
        let path = URL.cwd.appending(path: "Classes.swift")
        let code = """
            import Foundation
            func inspect(_ input: String) throws {
                let pattern = #/[👩‍💻]/#
                _ = try pattern.firstMatch(in: input)
                let scalar = pattern.matchingSemantics(.unicodeScalar)
                _ = try scalar.firstMatch(in: input)
                _ = try NSRegularExpression(pattern: "[🇩🇪]")
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let findings = SplitRegexGraphemeClassRule().validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [6, 7])
        #expect(findings.first?.reason.contains("U+1F469 U+200D U+1F4BB") == true)
        #expect(findings.last?.reason.contains("U+1F1E9 U+1F1EA") == true)
    }
}
