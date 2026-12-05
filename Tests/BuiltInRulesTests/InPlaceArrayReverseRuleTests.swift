import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct InPlaceArrayReverseRuleTests {
    @Test
    func resolvesLocalArraysAndStandardConstructors() throws {
        let config = try #require(makeConfig(["severity": "error"], "in_place_array_reverse"))
        let source = #"""
            typealias Values = [Int]
            func update(_ input: Values) -> Values {
                var values = input
                let original = values
                values = values.reversed()
                values = Swift.Array(values.reversed())
                values = Values.init(values.reversed())
                values = [Int](values.reversed())
                values = .init(values.reversed())
                _ = original
                return values
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [5, 6, 7, 8, 9])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesDistinctVariablesObservedStorageAndInoutParameters() throws {
        let config = try #require(makeConfig(nil, "in_place_array_reverse"))
        let source = #"""
            var global = [1, 2]
            struct Box {
                var items = [1, 2]
                mutating func update() { items = items.reversed() }
            }
            func change(_ items: inout [Int], _ others: [Int]) {
                var observed = [1, 2] { didSet { print(observed) } }
                observed = observed.reversed()
                items = items.reversed()
                var target = items
                target = others.reversed()
                global = global.reversed()
                var slice = items[...]
                slice = ArraySlice(slice.reversed())
                _ = target
            }
            func inspect() -> Int {
                var values = [1, 2]
                values.reserveCapacity(100)
                values = values.reversed()
                return values.capacity
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func preservesCustomMethodsAndEvaluatedMetatypes() throws {
        let config = try #require(makeConfig(nil, "in_place_array_reverse"))
        let source = #"""
            extension Array where Element == Int {
                func reversed() -> [Int] { [42] }
            }
            extension Array where Element == String {
                mutating func reverse() { removeAll() }
            }
            func update() {
                var numbers = [1, 2]
                numbers = numbers.reversed()
                var words = ["a", "b"]
                words = words.reversed()
                var flags = [false, true]
                func factory() -> [Bool].Type { print("effect"); return [Bool].self }
                flags = factory().init(flags.reversed())
                let type = [Bool].self
                flags = type.init(flags.reversed())
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
