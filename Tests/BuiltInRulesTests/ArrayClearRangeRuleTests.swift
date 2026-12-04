import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ArrayClearRangeRuleTests {
    @Test
    func resolvesWholeRangesAndPreservesReservedCapacity() throws {
        let config = try #require(makeConfig(["severity": "error"], "array_clear_range"))
        let source = #"""
            typealias Values = [Int]
            func clear(_ input: inout Values) {
                var values = input
                let snapshot = values
                values.reserveCapacity(100)
                values.removeSubrange(values.indices)
                values.removeSubrange(0..<values.count)
                values.replaceSubrange(values.startIndex..<values.endIndex, with: [])
                values[values.indices] = []
                input[...] = []
                input.removeSubrange(input.startIndex...)
                input.replaceSubrange(..<input.endIndex, with: [])
                input[0...] = []
                input[..<input.count] = []
                values.append(contentsOf: snapshot)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == Array(6...14))
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesPartialRangesOtherCollectionsAndObservableBindings() throws {
        let config = try #require(makeConfig(nil, "array_clear_range"))
        let source = #"""
            struct Box {
                var items = [1, 2]
                mutating func clear() { items.removeSubrange(items.indices) }
            }
            func change(_ items: inout [Int], _ others: [Int]) {
                var observed = [1, 2] { didSet { print(observed) } }
                observed.removeSubrange(observed.indices)
                items.removeSubrange(1..<items.count)
                items[1...] = []
                items[..<items.startIndex] = []
                items[others.indices] = []
                items.replaceSubrange(items.indices, with: [1])
                var slice = items[...]
                slice.removeSubrange(slice.indices)
                var text = "abc"
                text.removeSubrange(text.startIndex..<text.endIndex)
                items = []
                items.removeAll(keepingCapacity: false)
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func preservesOverriddenOperationsAndProposedRemoval() throws {
        let config = try #require(makeConfig(nil, "array_clear_range"))
        let source = #"""
            extension Array where Element == Int {
                mutating func removeSubrange(_ range: Range<Int>) { append(range.count) }
            }
            extension Array where Element == String {
                mutating func removeAll(keepingCapacity keep: Bool) { append("retained") }
            }
            extension Array where Element == Bool {
                var indices: Range<Int> { 0..<0 }
            }
            func clear(_ numbers: inout [Int], _ words: inout [String], _ flags: inout [Bool]) {
                numbers.removeSubrange(numbers.indices)
                words[...] = []
                flags[flags.indices] = []
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
