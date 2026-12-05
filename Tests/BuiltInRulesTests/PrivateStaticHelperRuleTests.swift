@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct PrivateStaticHelperRuleTests {
    @Test
    func keepsAnInstanceCallCapturedByAnAutoclosure() throws {
        let config = try #require(makeConfig(nil, PrivateStaticHelperRule.identifier))
        let file = Example(code: """
            func later(_ body: @autoclosure @escaping () -> Int) -> () -> Int { body }
            final class Meter {
                private func doubled(_ value: Int) -> Int { value * 2 }
                func direct(_ value: Int) -> Int { doubled(value) }
                func deferred(_ value: Int) -> () -> Int { later(self.doubled(value)) }
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
