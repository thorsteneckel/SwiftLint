import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct UnreachableRegexBackreferenceRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func distinguishesImpossibleAndPreviouslyCapturedAlternatives() throws {
        let path = URL.cwd.appending(path: "References.swift")
        let code = ##"""
            import Foundation
            func test() throws {
                _ = try Regex(#"(a)|(b)\1"#)
                _ = try NSRegularExpression(pattern: #"(?:(a)|(b)\1)+"#)
                _ = try NSRegularExpression(pattern: #"(?<first>a\k<first>)"#)
                _ = #/(a)?\1/#
            }
            """##
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let findings = UnreachableRegexBackreferenceRule().validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [3, 5])
    }
}
