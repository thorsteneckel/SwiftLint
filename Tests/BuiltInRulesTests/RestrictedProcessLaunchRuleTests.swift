import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct RestrictedProcessLaunchRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesCallsModulesAndApprovedLiteralPrograms() throws {
        let path = URL.cwd.appending(path: "Policy.swift")
        let code = """
            import Foundation
            struct Other { func run() {} }
            func check(_ task: Process, tool: URL) throws {
                let delayed = task.run
                _ = delayed
                Other().run()
                try task.run()
                _ = try Process.run(tool, arguments: [])
                _ = try Process.run(URL(fileURLWithPath: "/approved/tool"), arguments: [])
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path))
        var args = [path.filepath, "-module-name", "Application"]
        let sdk = sdkPath()
        if !sdk.isEmpty {
            args += ["-sdk", sdk]
        }
        let policy = try RestrictedProcessLaunchRule(configuration: [
            "consumer_modules": ["Application"],
            "allowed_executables": ["/approved/tool"],
        ])
        #expect(policy.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [7, 8])
        args[2] = "ProcessTools"
        #expect(policy.validate(file: file, compilerArguments: args).isEmpty)
    }
}
