@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ParameterizedTestDefaultRuleTests {
    @Test
    func checksLiteralCasesAndRetainsDefaultsUsedByOtherCalls() throws {
        let config = try #require(makeConfig(nil, ParameterizedTestDefaultRule.identifier))
        let file = Example(code: """
            import Testing
            @Test(arguments: [1, 2])
            private func number(_ number: Int = 0) {}
            @Test(arguments: [(1, "a"), (2, "b")])
            private func pair(_ number: Int = 0, _ word: String = "") {}
            @Test(arguments: [true, false])
            private func directlyCalled(_ flag: Bool = false) {}
            func helper() { directlyCalled() }
            """)
        let found = violations(file, config: config, requiresFileOnDisk: true)
        #expect(found.compactMap(\.location.line) == [3, 5, 5])
    }
}
