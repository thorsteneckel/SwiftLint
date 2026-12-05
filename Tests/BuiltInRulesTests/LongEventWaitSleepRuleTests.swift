import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct LongEventWaitSleepRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksOnlyRelativeSleepsInConfiguredEventWaits() throws {
        let path = URL.cwd.appending(path: "Events.swift")
        let code = """
            @available(macOS 13, *)
            struct Listener {
                func waitForChange() async throws {
                    let delay: Duration = .milliseconds(2_001)
                    try await Task.sleep(for: delay)
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    try await Task.sleep(nanoseconds: UInt64.max)
                    try await Task.sleep(for: .seconds(2.5), clock: .continuous)
                    try await Task.sleep(until: ContinuousClock.now.advanced(by: .seconds(3)), clock: .continuous)
                    _ = Task { try await Task.sleep(for: .seconds(3)) }
                }
                func refresh() async throws { try await Task.sleep(for: .seconds(3)) }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = try LongEventWaitSleepRule(configuration: [
            "event_wait_functions": ["App.Listener.waitForChange()"],
            "minimum_seconds": 2,
        ])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [5, 7])
        #expect(LongEventWaitSleepRule().validate(file: file, compilerArguments: args).isEmpty)
    }
}
