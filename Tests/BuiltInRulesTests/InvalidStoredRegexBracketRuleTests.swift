import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct InvalidStoredRegexBracketRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksTheSelectedDialectAndTheStoredPatternsByteOffset() throws {
        let path = URL.cwd.appending(path: "Brackets.swift")
        let code = """
            import Foundation
            func check() throws {
                let pattern = "界[]]"
                let alias = pattern
                _ = try Regex(alias)
                _ = try NSRegularExpression(pattern: alias)
                let misplaced = "[a](]"
                _ = try NSRegularExpression(pattern: misplaced)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = InvalidStoredRegexBracketRule()
        let findings = rule.validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [5, 8])
        #expect(findings.first?.reason.contains("UTF-8 byte 4") == true)
    }
}
