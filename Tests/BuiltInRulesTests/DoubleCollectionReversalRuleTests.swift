@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DoubleCollectionReversalRuleTests {
    @Test
    func keepsArraySliceIndicesAndMaterialization() throws {
        let config = try #require(makeConfig(nil, DoubleCollectionReversalRule.identifier))
        let file = Example(code: """
            func f(_ input: [Int], _ slice: ArraySlice<Int>) {
                let restored = slice.reversed().reversed()
                let sorted = input.sorted().reversed().reversed()
                let materialized = Array(slice.reversed()).reversed()
                print(restored.startIndex, sorted, materialized)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3])
    }
}
