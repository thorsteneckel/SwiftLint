@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct StringSplitEndFieldRuleTests {
    @Test
    func accountsForBothEmptyFieldPolicies() throws {
        let config = try #require(makeConfig(nil, StringSplitEndFieldRule.identifier))
        let file = Example(code: """
            func f(_ text: String, _ slice: Substring, _ c: Character, _ omit: Bool) {
                let first = text.split(separator: c, omittingEmptySubsequences: false).first
                let last = slice.split(separator: c).last
                let empty = text.split(separator: c, omittingEmptySubsequences: false).last
                let limited = text.split(separator: c, maxSplits: 3).first
                let unknown = text.split(separator: c, omittingEmptySubsequences: omit).last
                print(first as Any, last as Any, empty as Any, limited as Any, unknown as Any)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3, 4])
        #expect(findings.contains { $0.reason.contains("maxSplits: 1") })
        #expect(findings.contains { $0.reason.contains("nonempty") })
        #expect(findings.contains { $0.reason.contains("trailing separator") })
    }
}
