@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ContainsOverEqualityMapRuleTests {
    @Test
    func findsAnImmutableSearchValueInANonzeroBasedSlice() throws {
        let config = try #require(makeConfig(nil, ContainsOverEqualityMapRule.identifier))
        let file = Example(code: """
            func includes(_ source: [UInt8], target: UInt8) -> Bool {
                let slice = source.dropFirst()
                let needle = target
                return slice.map({ value in return needle == value }).contains(true)
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == 1)
    }
}
