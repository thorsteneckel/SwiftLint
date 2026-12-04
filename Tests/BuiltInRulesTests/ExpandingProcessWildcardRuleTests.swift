import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ExpandingProcessWildcardRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func distinguishesShellExpansionAndSeparateArguments() throws {
        let path = URL.cwd.appending(path: "Expansion.swift")
        let code = """
            import Foundation
            func example() throws {
                let shell = URL(fileURLWithPath: "/bin/sh")
                let printf = URL(fileURLWithPath: "/usr/bin/printf")
                _ = try Process.run(shell, arguments: ["-c", "printf %s *.swift"])
                _ = try Process.run(shell, arguments: ["-c", "printf %s '*.swift'"])
                _ = try Process.run(printf, arguments: ["%s", "*.swift"])
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let violations = ExpandingProcessWildcardRule().validate(file: file, compilerArguments: args)
        #expect(violations.compactMap(\.location.line) == [5])
    }
}
