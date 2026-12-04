import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct LibraryProcessExitRuleTests {
    @Test
    func selectsReusableModules() throws {
        let rule = try LibraryProcessExitRule(configuration: ["consumer_modules": ["Domain", "Services"]])
        let source = URL(fileURLWithPath: "/Sources/Worker.swift")
        #expect(rule.configuration.applies(to: source, compilerArguments: ["-module-name", "Domain"]))
        #expect(!rule.configuration.applies(to: source, compilerArguments: ["-module-name", "CLITests"]))
        #expect(!rule.configuration.applies(to: source, compilerArguments: []))
        #expect(!rule.configuration.applies(to: URL(fileURLWithPath: "/Sources/main.swift"),
                                            compilerArguments: ["-module-name", "Services"]))
    }

    #if canImport(Darwin)
    @Test
    func distinguishesEntryPointAndLibraryCalls() throws {
        let config = try #require(makeConfig(nil, LibraryProcessExitRule.identifier))
        let example = Example(code: """
            import Darwin
            @main struct Tool {
                static func main() { exit(1) }
                static func check() { Darwin._exit(1) }
            }
            func stop() { (Darwin._Exit)(1) }
            func stop(_ exit: (Int32) -> Void) { exit(1) }
            """)
        let findings = violations(example, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4, 6])
    }
    #endif
}
