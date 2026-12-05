import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct NamedRegexMatchCapturesRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func groupsDistinctAccessesByMatchIdentity() throws {
        let path = URL.cwd.appending(path: "Captures.swift")
        let code = """
            import Foundation
            @available(macOS 13, *)
            func check(_ input: String) throws {
                let pattern = #/([a-z]+)-([0-9]+)/#
                if let match = input.wholeMatch(of: pattern) {
                    let same = match
                    _ = (match.output.1, same.output.2)
                }
                let regex = try NSRegularExpression(pattern: "([a-z]+)-([0-9]+)")
                if let result = regex.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)) {
                    _ = (result.range(at: 1), result.range(at: 2))
                }
                if let single = input.firstMatch(of: #/([a-z]+)/#) { _ = (single.output.0, single.output.1) }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let findings = NamedRegexMatchCapturesRule().validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [4, 9])
    }
}
