import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RedundantMappedArrayRuleTests {
    @Test
    func acceptsStandardEagerMapsAndPreservesThrows() throws {
        let config = try #require(makeConfig(["severity": "error"], "redundant_mapped_array"))
        let source = #"""
            func check(_ xs: [Int], _ slice: ArraySlice<Int>, _ set: Set<Int>, _ f: (Int) throws -> String) throws {
                let plain = Array(xs.map { $0 + 1 })
                let typed: [String] = .init(try slice.map(f))
                let throwing = try Swift.Array(set.map(f))
                let range = [Int]((0..<4).map { $0 * 2 })
                let dictionary = Array(["a": 1].map(\.value))
                _ = (plain, typed, throwing, range, dictionary)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [2, 3, 4, 5, 6])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesLazyCustomAndContextDependentResults() throws {
        let config = try #require(makeConfig(nil, "redundant_mapped_array"))
        let source = #"""
            struct Custom: Sequence {
                func makeIterator() -> Array<Int>.Iterator { [1].makeIterator() }
            }
            extension Array where Element == UInt8 {
                func map(_ transform: (UInt8) -> Int) -> [Int] { [] }
            }
            func factory() -> [Int].Type { print("factory"); return [Int].self }
            func check(_ xs: [Int], _ custom: Custom, _ bytes: [UInt8]) {
                let view = Array(xs.lazy.map { $0 + 1 })
                let other = Array(custom.map { $0 * 2 })
                let overloaded = Array(bytes.map { Int($0) })
                let widened = Array<Any>(xs.map { $0 + 1 })
                let typed = Array<Double>(xs.map { _ in 0 })
                let effects = factory().init(xs.map { $0 + 1 })
                _ = (view, other, overloaded, widened, typed, effects)
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
