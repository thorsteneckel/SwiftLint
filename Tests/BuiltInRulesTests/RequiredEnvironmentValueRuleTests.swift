@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RequiredEnvironmentValueRuleTests {
    @Test
    func reportsRequiredKeysWithoutEchoingFallbacksOrValues() throws {
        let config = try #require(makeConfig(["required_keys": ["APP_HOST"]], RequiredEnvironmentValueRule.identifier))
        let example = Example(code: """
            import Foundation
            let env = ProcessInfo.processInfo.environment
            let key = "APP_HOST"
            let host = env[key]
            let a = host!
            let b = env[key] ?? ""
            let c = env[key, default: ""]
            let d = env["OPTIONAL"] ?? ""
            let e = env[key] ?? "localhost"
            let ordinary = ["APP_HOST": "private-value"]
            let f = ordinary[key]!
            func read() -> String? { guard let value = env[key] else { return nil }; return value }
            """)
        let results = violations(example, config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line) == [5, 6, 7])
        #expect(results.allSatisfy { $0.reason == "Handle a missing value for the required variable 'APP_HOST'" })
    }
}
