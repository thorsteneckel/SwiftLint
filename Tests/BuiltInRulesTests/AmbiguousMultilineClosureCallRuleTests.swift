import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct AmbiguousMultilineClosureCallRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesBothStatementBoundariesAndTheInterveningTrivia() throws {
        let path = URL.cwd.appending(path: "Calls.swift")
        let code = """
            func build() {}
            func build(_ action: () -> Void) -> () -> Void { action(); return {} }
            func run() {
                build()
                { print("step") }()
                build()
                    { print("step") }()
                build() { print("step") }()
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = AmbiguousMultilineClosureCallRule()
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [5])
    }
}
