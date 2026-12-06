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

    @Test(arguments: [
        ("Precondition", "", 1),
        ("Note", "", 0),
        ("Precondition", "precondition(a.count == b.count)", 0),
    ])
    func checksDirectArrayReturns(callout: String, check: String, expectedCount: Int) throws {
        let config = try #require(makeConfig(nil, DebugOnlyZipLengthCheckRule.identifier))
        let file = Example(code: """
            /// - \(callout): a.count == b.count.
            public func pair(_ a: [Int], _ b: [Int]) -> [(Int, Int)] {
                \(check)
                return Array(zip(a, b))
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == expectedCount)
    }

    @Test(arguments: [
        "return zip(a, b)",
        "return Dictionary(uniqueKeysWithValues: zip(a, b))",
    ])
    func checksOtherDirectZipResults(statement: String) throws {
        let resultType = statement.contains("Dictionary") ? "[Int: Int]" : "Zip2Sequence<[Int], [Int]>"
        let config = try #require(makeConfig(nil, DebugOnlyZipLengthCheckRule.identifier))
        let file = Example(code: """
            /// - Precondition: a.count == b.count.
            public func pair(_ a: [Int], _ b: [Int]) -> \(resultType) {
                \(statement)
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == 1)
    }

    @Test(arguments: [
        """
        func zip(_ a: [Int], _ b: [Int]) -> Zip2Sequence<[Int], [Int]> { Swift.zip(a, b) }
        /// - Precondition: a.count == b.count.
        public func pair(_ a: [Int], _ b: [Int]) -> [(Int, Int)] { Array(zip(a, b)) }
        """,
        """
        /// - Precondition: a.count == b.count.
        public func pair(_ a: AnySequence<Int>, _ b: AnySequence<Int>) -> [(Int, Int)] {
            Array(zip(a, b))
        }
        """,
    ])
    func ignoresCustomZipAndSequences(source: String) throws {
        let config = try #require(makeConfig(nil, DebugOnlyZipLengthCheckRule.identifier))
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
