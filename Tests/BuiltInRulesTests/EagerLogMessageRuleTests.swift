#if canImport(os)
import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct EagerLogMessageRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func preservesPrivacyAndSkipsSharedValues() throws {
        let path = URL.cwd.appending(path: "Logging.swift")
        let code = #"""
            import os
            func render() -> String { "details" }
            func log(_ logger: Logger) {
                let eager = render()
                logger.info("\(eager, privacy: .private(mask: .hash))")
                let shared = render()
                logger.info("\(shared, privacy: .public)")
                print(shared)
            }
            """#
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), "-target", "arm64-apple-macosx14.0", path.filepath]
        let rule = try EagerLogMessageRule(configuration: ["deferable_functions": ["App.render()"]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [4])
    }
}
#endif
