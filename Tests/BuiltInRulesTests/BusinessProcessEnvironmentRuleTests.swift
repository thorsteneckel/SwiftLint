import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct BusinessProcessEnvironmentRuleTests {
    @Test
    func allowsConfigurationAdaptersAndTestModules() throws {
        let rule = try BusinessProcessEnvironmentRule(configuration: ["consumer_modules": ["Domain"]])
        let source = URL(fileURLWithPath: "/Sources/Read.swift")
        #expect(rule.configuration.applies(to: source, compilerArguments: ["-module-name", "Domain"]))
        #expect(!rule.configuration.applies(to: source, compilerArguments: ["-module-name", "Adapter"]))
        #expect(!rule.configuration.applies(to: source, compilerArguments: ["-module-name", "DomainTests"]))
    }

    @Test
    func reportsOnlyFoundationProcessStateAndOmitsKeys() throws {
        let config = try #require(makeConfig(nil, BusinessProcessEnvironmentRule.identifier))
        let example = Example(code: """
            import Foundation
            struct Local { var environment: [String: String] }
            func inspect(_ local: Local) {
                _ = ProcessInfo.processInfo.environment["PRIVATE_SETTING"]
                _ = local.environment["PRIVATE_SETTING"]
            }
            """)
        let findings = violations(example, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4])
        #expect(findings.allSatisfy { !$0.reason.contains("PRIVATE_SETTING") })
    }

    #if canImport(Darwin)
    @Test
    func protectsShadowedEnvironmentFunctions() throws {
        let config = try #require(makeConfig(nil, BusinessProcessEnvironmentRule.identifier))
        let example = Example(code: """
            import Darwin
            func inspect(_ getenv: (String) -> Int) {
                _ = getenv("EXAMPLE")
                _ = Darwin.getenv("EXAMPLE")
            }
            """)
        let findings = violations(example, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4])
    }
    #endif
}
