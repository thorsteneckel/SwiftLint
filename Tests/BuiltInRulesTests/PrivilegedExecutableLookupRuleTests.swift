import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct PrivilegedExecutableLookupRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksOnlyInheritedDiscoveryInTheSelectedRole() throws {
        let path = URL.cwd.appending(path: "Role.swift")
        let code = """
            import Foundation
            func service() throws {
                let env = URL(fileURLWithPath: "/usr/bin/env")
                _ = try Process.run(env, arguments: ["true"])
                _ = try Process.run(env, arguments: ["/usr/bin/true"])
                _ = try Process.run(env, arguments: ["PATH=/usr/bin", "true"])
            }
            func developer() throws {
                _ = try Process.run(URL(fileURLWithPath: "/usr/bin/env"), arguments: ["true"])
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let config = ["privileged_functions": ["Fixture.service()"]]
        let rule = try PrivilegedExecutableLookupRule(configuration: config)
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [4])
        #expect(PrivilegedExecutableLookupRule().validate(file: file, compilerArguments: args).isEmpty)
    }
}
