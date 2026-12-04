@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct EnumKeyedOptionsRuleTests {
    @Test
    func checksAllDocumentedOptionKeysAndPrivateCallers() throws {
        let config = try #require(makeConfig(nil, EnumKeyedOptionsRule.identifier))
        let file = Example(code: """
            fileprivate enum Feature: String { case first = "flag.first", second = "flag.second" }
            /// Checks options keyed by `Feature`.
            fileprivate func isEnabled(options: [String: Bool]) -> Bool {
                options[Feature.first.rawValue] == true || options[Feature.second.rawValue] == true
            }
            private func first() -> Bool { isEnabled(options: [Feature.first.rawValue: true]) }
            private func second() -> Bool { isEnabled(options: [Feature.second.rawValue: false]) }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == 1)
    }
}
