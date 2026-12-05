@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RestrictedGlobalSymbolRuleTests {
    @Test
    func usesTheConsumerModuleFromTheCompilerInvocation() throws {
        let rule = try RestrictedGlobalSymbolRule(configuration: [
            "consumer_modules": ["Domain", "Services"],
            "symbols": ["Clock.now()": "injected time"],
        ])
        #expect(rule.configuration.applies(to: ["-module-name", "Domain", "File.swift"]))
        #expect(rule.configuration.applies(to: ["File.swift", "-module-name", "Services"]))
        #expect(!rule.configuration.applies(to: ["-module-name", "Adapters"]))
        #expect(!rule.configuration.applies(to: ["File.swift"]))
        #expect(!rule.configuration.applies(to: ["-module-name"]))
        #expect(RestrictedGlobalSymbolRule().configuration.applies(to: []))
    }

    @Test
    func filtersShadowingAndMemberReferences() throws {
        let config = try #require(makeConfig(
            ["symbols": ["Swift.abs(_:)": "the injected operation"]], RestrictedGlobalSymbolRule.identifier
        ))
        let source = Example(code: """
            struct Calculator { func abs(_ x: Int) -> Int { x } }
            func work(_ abs: (Int) -> Int, calculator: Calculator) {
                _ = abs(-2)
                _ = calculator.abs(-2)
                _ = Swift.abs(-2)
            }
            """)
        let findings = violations(source, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [5])
    }
}
