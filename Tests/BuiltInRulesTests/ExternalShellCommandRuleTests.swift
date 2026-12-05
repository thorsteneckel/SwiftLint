import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ExternalShellCommandRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func distinguishesTheCommandOperandFromPositionalArguments() throws {
        let path = URL.cwd.appending(path: "Worker.swift")
        let code = #"""
            import Foundation
            func work(_ name: String) throws {
                let shell = URL(fileURLWithPath: "/bin/sh")
                _ = try Process.run(shell, arguments: ["-c", name])
                _ = try Process.run(shell, arguments: ["-c", "printf '%s' \"$1\"", "worker", name])
                let command = "echo \(name)"
                _ = try Process.run(shell, arguments: ["-eu", "-c", command])
                guard ["date", "pwd"].contains(name) else { return }
                _ = try Process.run(shell, arguments: ["-c", name])
            }
            """#
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let source = ["function": "Fixture.work(_:)", "parameter": "name"]
        let rule = try ExternalShellCommandRule(configuration: ["external_parameters": [source]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [4, 7])
    }
}
