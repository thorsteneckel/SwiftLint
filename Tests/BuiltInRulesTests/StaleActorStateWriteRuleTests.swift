import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct StaleActorStateWriteRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func distinguishesTheCapturedFieldFromAnExplicitMergeOrRecheck() throws {
        let path = URL.cwd.appending(path: "Counter.swift")
        let code = """
            actor Counter {
                var value = 0
                func adjust(_ amount: Int) async {
                    let before = self.value
                    await Task.yield()
                    value = before + amount
                    let initial = value
                    await Task.yield()
                    value = value + initial
                    let old = value
                    await Task.yield()
                    guard value == old else { return }
                    value = old + 1
                }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = StaleActorStateWriteRule()
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [6])
    }
}
