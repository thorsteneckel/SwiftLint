@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DoubleBooleanNegationRuleTests {
    @Test
    func verifiesTheOperandAndReportsDisjointPairs() throws {
        let config = try #require(makeConfig(nil, DoubleBooleanNegationRule.identifier))
        let file = Example(code: """
            typealias Truth = Bool
            struct Flags { static prefix func ! (_ value: Self) -> Bool { true } }
            func value(_ flag: Truth, _ custom: Flags, _ optional: Bool!) {
                _ = !(!(!(!flag)))
                _ = !(!custom)
                _ = !(!optional)
                _ = !(!(!flag))
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4, 4, 7])
    }
}
