import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SetInsertLoopRuleTests {
    @Test
    func resolvesTheGenericSetUnionAndLoopBinding() throws {
        let config = try #require(makeConfig(["severity": "error"], "set_insert_loop"))
        let source = #"""
            typealias IDs = Set<Int>
            func add(_ ids: inout IDs, _ src: [Int], _ slice: ArraySlice<Int>, _ set: IDs, _ extra: Int) {
                for value in src { ids.insert(value) }
                for value in slice { _ = ids.insert(value) }
                for value in set { ids.insert(value) }
                for value in [extra, 0, 0] { ids.insert(value) }
                for value in 1...4 { ids.insert(value) }
                let contiguous = ContiguousArray(src)
                for value in contiguous { ids.insert(value) }
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [3, 4, 5, 6, 7, 9])
        #expect(results.allSatisfy { $0.severity == .error })
        #expect(results.contains { $0.reason.contains("ids.formUnion(src)") })
    }

    @Test
    func preservesFiltersResultsEffectsObserversAndCustomSequences() throws {
        let config = try #require(makeConfig(nil, "set_insert_loop"))
        let source = #"""
            func add(_ ids: inout Set<Int>, src: [Int], lazy: AnySequence<Int>) {
                var watched = ids { didSet { print(watched.count) } }
                for value in src { watched.insert(value) }
                for value in src where value > 0 { ids.insert(value) }
                for value in src { print(ids.insert(value).inserted) }
                for value in src { if value == 0 { break }; ids.insert(value) }
                for value in src { ids.insert(value + 1) }
                for value in src { ids.insert(value); print(value) }
                for value in lazy { ids.insert(value) }
                for value in ids { ids.insert(value) }
                func choose() -> Int { print("choose"); return 0 }
                for value in [1, choose()] { ids.insert(value) }
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func preservesCustomHashingAndMethodOverloads() throws {
        let config = try #require(makeConfig(nil, "set_insert_loop"))
        let source = #"""
            struct ID: Hashable {
                let value: Int
                func hash(into hasher: inout Hasher) { print(value); hasher.combine(value) }
            }
            extension Set where Element == Int {
                mutating func insert(_ value: Int) { print(value) }
            }
            extension Set where Element == String {
                mutating func formUnion(_ words: [String]) { print(words) }
            }
            func add(_ numbers: inout Set<Int>, _ names: inout Set<String>, _ ids: inout Set<ID>,
                     _ integers: [Int], _ words: [String], _ keys: [ID]) {
                for value in integers { numbers.insert(value) }
                for word in words { names.insert(word) }
                for key in keys { ids.insert(key) }
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
