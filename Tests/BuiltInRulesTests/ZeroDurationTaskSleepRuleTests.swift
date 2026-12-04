@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ZeroDurationTaskSleepRuleTests {
    @Test
    func preservesCancellationHandlingAndOptionalResults() throws {
        let config = try #require(makeConfig(nil, ZeroDurationTaskSleepRule.identifier))
        let file = Example(code: """
            @available(macOS 13, iOS 16, *)
            func pause() async throws {
                try? await Task.sleep(nanoseconds: 0)
                let result = try? await Task.sleep(nanoseconds: 0)
                _ = result
                _ = try? await Task.sleep(for: Duration.zero)
                try await Task.sleep(nanoseconds: 0)
            }
            func result() async -> Void? { try? await Task.sleep(nanoseconds: 0) }
            @resultBuilder struct Builder { static func buildBlock(_ values: Void?...) {} }
            @Builder func inspect() async {
                try? await Task.sleep(nanoseconds: 0)
                try? await Task.sleep(nanoseconds: 0)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 6])
    }
}
