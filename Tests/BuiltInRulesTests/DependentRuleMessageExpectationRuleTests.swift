#if os(macOS)
import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct DependentRuleMessageExpectationRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func comparesConfiguredTextAgainstTheDiagnosticField() throws {
        let path = URL.cwd.appending(path: "Fixture.swift")
        let code = """
            import XCTest
            struct StyleViolation { let reason: String; let ruleIdentifier: String }
            enum Sample { static let message = "Reported text" }
            func check(_ actual: StyleViolation) {
                let expected = Sample.message
                XCTAssertEqual(actual.reason, expected)
                XCTAssertEqual(Sample.message, actual.reason)
                XCTAssertEqual(actual.reason, "Reported text")
                XCTAssertEqual(actual.ruleIdentifier, Sample.message)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = URL(fileURLWithPath: sdkPath())
        let developer = sdk.deletingLastPathComponent().deletingLastPathComponent()
        let arguments = [
            "-module-name",
            "SwiftLintCore",
            "-sdk",
            sdk.filepath,
            "-F",
            developer.appendingPathComponent("Library/Frameworks").filepath,
            "-I",
            developer.appendingPathComponent("usr/lib").filepath,
            path.filepath,
        ]
        let rule = try DependentRuleMessageExpectationRule(configuration: [
            "fixed_message_sources": ["SwiftLintCore.Sample.message"],
        ])
        #expect(rule.validate(file: file, compilerArguments: arguments).compactMap(\.location.line) == [6, 7])
        #expect(DependentRuleMessageExpectationRule().validate(file: file, compilerArguments: arguments).isEmpty)
    }
}
#endif
