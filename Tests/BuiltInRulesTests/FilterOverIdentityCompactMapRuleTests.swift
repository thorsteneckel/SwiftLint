@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FilterOverIdentityCompactMapRuleTests {
    @Test
    func checksIdentityOrderAndOptionalElements() throws {
        let config = try #require(makeConfig(nil, FilterOverIdentityCompactMapRule.identifier))
        let file = Example(code: """
            func f(_ ints: [Int], _ optionals: [Int?], _ flags: [Bool], _ observe: (Int) -> Bool) {
                let positives = ints.compactMap { $0 > 0 ? $0 : nil }
                let selected = flags.compactMap { flag in flag ? flag : nil }
                let mapped = ints.compactMap { $0 > 0 ? $0 + 1 : nil }
                let observed = ints.compactMap { observe($0) ? $0 : nil }
                let unwrapped: [Int] = optionals.compactMap { $0 == 0 ? $0 : nil }
                print(positives, selected, mapped, observed, unwrapped)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3])
    }
}
