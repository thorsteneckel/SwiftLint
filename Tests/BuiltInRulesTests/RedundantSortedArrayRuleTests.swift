import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RedundantSortedArrayRuleTests {
    @Test
    func checksMaterializationAndObservableTieOrder() throws {
        let config = try #require(makeConfig(["severity": "error"], "redundant_sorted_array"))
        let source = #"""
            typealias Rank = UInt32
            func show(_ xs: [Rank], _ words: [String], _ values: [Double]) {
                let numbers = Array(xs.sorted())
                let ordered = Swift.Array<Int>([4, 2].sorted(by: >))
                let descending = Array(xs.sorted().reversed())
                let ranks: [Rank] = xs.sorted().reversed()
                let view = xs.sorted().reversed()
                let text = Array(words.sorted().reversed())
                let distances = Array(values.sorted().reversed())
                let custom = Array(xs.sorted(by: >).reversed())
                let widened = Array<Any>(xs.sorted())
                _ = (numbers, ordered, descending, ranks, view, text, distances, custom, widened)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [3, 4, 5, 6])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func typeChecksTheReplacementAgainstProjectOverloads() throws {
        let config = try #require(makeConfig(nil, "redundant_sorted_array"))
        let source = #"""
            func > (lhs: Int, rhs: Int) -> Bool { false }
            struct Words {
                func sorted() -> [String] { [] }
            }
            struct ArrayBox {
                init(_ values: [Int]) {}
            }
            func factory() -> [Int].Type { print("factory"); return [Int].self }
            var metatype: [Int].Type { print("getter"); return [Int].self }
            func show(_ xs: [Int], _ words: Words) {
                let descending = Array(xs.sorted().reversed())
                let text = Array(words.sorted())
                let box = ArrayBox(xs.sorted())
                _ = factory().init(xs.sorted())
                _ = metatype.init(xs.sorted().reversed())
                _ = (descending, text, box)
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func skipsAProjectDescendingSortOverload() throws {
        let config = try #require(makeConfig(nil, "redundant_sorted_array"))
        let source = #"""
            extension Array where Element == UInt8 {
                func sorted(by compare: (Element, Element) -> Bool) -> [Element] { [] }
            }
            func ranks(_ xs: [UInt8]) -> [UInt8] {
                Array(xs.sorted().reversed())
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
