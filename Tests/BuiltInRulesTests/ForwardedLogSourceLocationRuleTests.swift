import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ForwardedLogSourceLocationRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func distinguishesCallSiteDefaultsAndForwardedParameters() throws {
        let path = URL.cwd.appending(path: "Wrapper.swift")
        let code = """
            struct Reporter {
                func warning(_ text: String, file: String = #fileID, line: UInt = #line) {}
            }
            func warn(_ r: Reporter, file: String = #fileID, line: UInt = #line) {
                r.warning("one")
                r.warning("two", file: file, line: line)
                let here: UInt = #line
                r.warning("three", file: file, line: here)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = try ForwardedLogSourceLocationRule(configuration: [
            "forwarding_wrappers": ["App.warn(_:file:line:)"],
            "logging_functions": ["App.Reporter.warning(_:file:line:)"],
        ])
        let findings = rule.validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [5, 8])
        #expect(findings.last?.reason.contains("wrapper's line") == true)
    }
}
