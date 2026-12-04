import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RedundantFullArraySliceRuleTests {
    @Test
    func usesOnlyTheStandardFullSliceAndArrayInitializer() throws {
        let config = try #require(makeConfig(["severity": "error"], "redundant_full_array_slice"))
        let source = #"""
            extension Array where Element == String {
                subscript(_: UnboundedRange) -> ArraySlice<String> { self[0..<0] }
            }
            extension Array where Element == UInt8 {
                init(_ bytes: ArraySlice<UInt8>) { self = [] }
            }
            func use(_ numbers: [Int], _ strings: [String], _ bytes: [UInt8]) {
                let whole = Swift.Array(numbers[...])
                let typed: [Int] = .init(numbers[...])
                let partial = Array(numbers[1...])
                let bounded = Array(numbers[numbers.startIndex..<numbers.endIndex])
                let customSubscript = Array(strings[...])
                let customInitializer = Array(bytes[...])
                let slice = numbers[1...]
                let materialized = Array(slice[...])
                print(whole, typed, partial, bounded, customSubscript, customInitializer, materialized)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [8, 9])
        #expect(results.allSatisfy { $0.severity == .error })
    }
}
