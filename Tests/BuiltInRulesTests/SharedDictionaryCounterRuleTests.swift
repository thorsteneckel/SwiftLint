@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SharedDictionaryCounterRuleTests {
    @Test
    func detectsAnExpectationCapturedBeforeTheOtherKeyChanges() throws {
        let config = try #require(makeConfig(nil, SharedDictionaryCounterRule.identifier))
        let file = Example(code: """
            final class Counter { var value = 0 }
            func check() {
                let initial = Counter()
                let counters = ["first": initial, "second": initial]
                let before = counters["second"]?.value
                counters["first"]?.value &+= 1
                precondition(counters["second"]?.value == before)
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == 1)
    }
}
