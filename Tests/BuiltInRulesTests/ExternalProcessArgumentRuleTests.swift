import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ExternalProcessArgumentRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksTheSelectedProgramAndItsArgumentContract() throws {
        let path = URL.cwd.appending(path: "Worker.swift")
        let code = """
            import Foundation
            func work(_ name: String) throws {
                let printf = URL(fileURLWithPath: "/usr/bin/printf")
                _ = try Process.run(printf, arguments: [name])
                _ = try Process.run(printf, arguments: ["%s", name])
                _ = try Process.run(URL(fileURLWithPath: name), arguments: [])
                guard ["summary", "detail"].contains(name) else { return }
                _ = try Process.run(printf, arguments: [name])
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let source = ["function": "Fixture.work(_:)", "parameter": "name"]
        let approved: [String: Any] = ["executable": "/usr/bin/printf", "index": 1]
        let settings: [String: Any] = ["external_parameters": [source], "allowed_arguments": [approved]]
        let rule = try ExternalProcessArgumentRule(configuration: settings)
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [4, 6])
    }
}
