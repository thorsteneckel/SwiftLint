import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct PlainStringRegexTestRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func preservesTheMatchBoundaryAndUnicodeSemantics() throws {
        let path = URL.cwd.appending(path: "Strings.swift")
        let code = """
            import Foundation
            @available(macOS 13, *)
            func check(_ s: String, _ sub: Substring) {
                _ = s.contains(#/café/#)
                _ = sub.prefixMatch(of: #/abc/#) != nil
                _ = s.wholeMatch(of: #/abc/#) != nil
                _ = s.firstMatch(of: #/abc/#) == nil
                _ = s.wholeMatch(of: #/a$/#) != nil
                _ = s.contains(#/abc/#.ignoresCase())
                _ = s.firstMatch(of: #/abc/#)?.output
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let findings = PlainStringRegexTestRule().validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [4, 5, 6, 7])
    }
}
