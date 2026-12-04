@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DictionaryIterationProjectionRuleTests {
    @Test
    func checksOnlyImmutableStandardDictionaries() throws {
        let config = try #require(makeConfig(nil, DictionaryIterationProjectionRule.identifier))
        let file = Example(code: """
            func iterate(_ d: [String: Int], mutable: inout [String: Int]) {
                for (key, _) in d { print(key) }
                for (_, value) in d where value > 0 { print(value) }
                let alias = d
                for (key, _) in alias { print(key) }
                for (_, value) in mutable { mutable.removeAll(); print(value) }
                for (_, _) in d { print("item") }
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3, 5])
    }
}
