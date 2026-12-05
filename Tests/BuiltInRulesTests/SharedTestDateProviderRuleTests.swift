@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SharedTestDateProviderRuleTests {
    @Test(arguments: [
        ("1.0000000000000002", 0),
        ("1.5", 2),
    ])
    func comparesResultingDates(second: String, expectedCount: Int) throws {
        let config = try #require(makeConfig(nil, SharedTestDateProviderRule.identifier))
        let file = Example(code: """
            import Foundation
            import Testing
            @MainActor enum ClockProvider { static var now: () -> Date = Date.init }
            @Suite @MainActor struct Dates {
                @Test func first() async {
                    ClockProvider.now = { Date(timeIntervalSince1970: 1) }
                    await Task.yield()
                    _ = ClockProvider.now()
                }
                @Test func second() async {
                    ClockProvider.now = { Date(timeIntervalSince1970: \(second)) }
                    await Task.yield()
                    _ = ClockProvider.now()
                }
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == expectedCount)
    }
}
