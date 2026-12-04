@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DebugOnlyZipLengthCheckRuleTests {
    @Test(arguments: [("Precondition", 1), ("Note", 0)])
    func requiresTheEqualLengthContractForADictionary(callout: String, expectedCount: Int) throws {
        let config = try #require(makeConfig(nil, DebugOnlyZipLengthCheckRule.identifier))
        let file = Example(code: """
            /// - \(callout): values.count == keys.count.
            public func index(_ keys: [Int], _ values: [String]) -> [Int: String] {
                assert(keys.count == values.count)
                return Dictionary(uniqueKeysWithValues: zip(keys, values))
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == expectedCount)
    }
}
