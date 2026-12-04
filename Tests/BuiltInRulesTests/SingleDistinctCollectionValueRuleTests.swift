import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SingleDistinctCollectionValueRuleTests {
    @Test
    func checksRepeatedlyIterableStandardScalarArrays() throws {
        let config = try #require(makeConfig(["severity": "error"], "single_distinct_collection_value"))
        let source = """
            typealias Names = ArraySlice<String>
            func check(_ a: [UInt16], _ names: Names, _ firstValue: ContiguousArray<Character>) {
                _ = Set(a).count == 1
                _ = 1 == Set(names).count
                _ = Set(firstValue).count == 1
                _ = Set(a).count == 2
            }
            """
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [3, 4, 5])
        #expect(findings.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesNonreflexiveElementsCustomEqualityAndSinglePassSequences() throws {
        let config = try #require(makeConfig(nil, "single_distinct_collection_value"))
        let source = """
            struct Value: Hashable {}
            struct Source: Sequence {
                func makeIterator() -> IndexingIterator<[Int]> { [1, 2].makeIterator() }
            }
            extension Array where Element == Int8 {
                var first: Int8? { nil }
            }
            func check(_ a: [Double], _ b: [Value], _ c: Source, _ d: [Int8], _ e: [Int?]) {
                _ = Set(a).count == 1
                _ = Set(b).count == 1
                _ = Set(c).count == 1
                _ = Set(d).count == 1
                _ = Set(e).count == 1
            }
            """
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
