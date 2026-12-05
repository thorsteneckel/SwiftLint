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

    @Test(arguments: [("assert", 1), ("precondition", 0)])
    func requiresReleaseValidationBeforeMappingPairs(check: String, expectedCount: Int) throws {
        let config = try #require(makeConfig(nil, DebugOnlyZipLengthCheckRule.identifier))
        let file = Example(code: """
            /// - Precondition: lhs.count == rhs.count.
            public func sum(_ lhs: [Int], _ rhs: [Int]) -> [Int] {
                \(check)(lhs.count == rhs.count)
                return zip(lhs, rhs).map { $0 + $1 }
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == expectedCount)
    }
}
