import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ArrayTailAccessRuleTests {
    @Test
    func checksEmptyInputOptionalityAndSliceIndices() throws {
        let config = try #require(makeConfig(["severity": "error"], "array_tail_access"))
        let source = #"""
            func check(_ xs: [Int], _ slice: ArraySlice<Int>, _ optional: [Int?], _ packed: ContiguousArray<Int>) {
                let copy = xs
                let a = copy.isEmpty ? nil : copy[copy.count - 1]
                let b = !slice.isEmpty ? slice[slice.index(before: slice.endIndex)] : nil
                let c = packed.isEmpty ? nil : packed[packed.endIndex - 1]
                let d = slice.isEmpty ? nil : slice[slice.count - 1]
                let e: Int? = optional.isEmpty ? nil : optional[optional.endIndex - 1]
                let f = xs[xs.count - 1]
                let g = xs.isEmpty ? nil : xs[slice.endIndex - 1]
                _ = (a, b, c, d, e, f, g)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line) == [3, 4, 5])
        #expect(results.map(\.reason) == ["Use copy.last", "Use slice.last", "Use packed.last"])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesClampingAndMaterialization() throws {
        let config = try #require(makeConfig(nil, "array_tail_access"))
        let source = #"""
            func take(_ xs: [Int], _ slice: ArraySlice<Int>, _ n: Int) {
                _ = xs[Swift.max(0, xs.count - 3)...]
                _ = slice[max(slice.startIndex, slice.endIndex - 0)..<slice.endIndex]
                _ = Array(xs[max(xs.count - 12, 0)..<xs.count])
                _ = xs[max(0, xs.count - Swift.max(0, n))...]
                _ = xs[(xs.count - 3)...]
                _ = slice[max(0, slice.endIndex - 2)...]
                _ = slice[max(slice.startIndex, slice.count - 2)...]
                _ = xs[max(0, xs.count - n)...]
                _ = xs[max(0, xs.count - 2)..<xs.count - 1]
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line) == [2, 3, 4, 5])
        #expect(results.map(\.reason) == [
            "Use xs.suffix(3)",
            "Use slice.suffix(0)",
            "Use xs.suffix(12)",
            "Use xs.suffix(Swift.max(0, n))",
        ])
    }

    @Test
    func preservesComputedPropertiesAndProjectOverloads() throws {
        let config = try #require(makeConfig(nil, "array_tail_access"))
        let source = #"""
            extension Array where Element == Int {
                var last: Int? { -1 }
                func suffix(_ count: Int) -> ArraySlice<Int> { [] }
            }
            extension Array where Element == UInt {
                subscript(_ position: Int) -> UInt { 0 }
            }
            func inspect(_ values: [Int], _ strings: [String], _ unsigned: [UInt]) {
                var computed: [String] { print("read"); return strings }
                _ = values.isEmpty ? nil : values[values.count - 1]
                _ = values[Swift.max(0, values.count - 2)...]
                _ = unsigned.isEmpty ? nil : unsigned[unsigned.count - 1]
                _ = computed.isEmpty ? nil : computed[computed.count - 1]
                func max(_ a: Int, _ b: Int) -> Int { a }
                _ = strings[max(0, strings.count - 2)...]
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
