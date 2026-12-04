import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RedundantArrayLiteralInitRuleTests {
    @Test
    func preservesLiteralInferenceAndOverloadResolution() throws {
        let config = try #require(makeConfig(["severity": "error"], "redundant_array_literal_init"))
        let source = #"""
            extension Array where Element == String {
                init(_ strings: [String]) { self = strings + ["added"] }
            }
            let first = Swift.Array([1, 2])
            let bytes: [UInt8] = [UInt8]([1, 2])
            let explicit: [UInt8] = Swift.Array<UInt8>([3, 4])
            let contextual: [Int] = .init([])
            let chosen = Array(["a"])
            let inferred = Array<UInt8>([1])
            let widened: [Any] = Array<UInt8>([1])
            let slice = [1, 2][...]
            let materialized = Array(slice)
            let lazyCopy = Array([1, 2].lazy)
            func values() -> [Int] { return Array([1]) }
            func use(_ list: [Int]) {}
            func use(_ set: Set<Int>) {}
            func run() { use(Array([1])) }
            func make() -> [Int] {
                var Array: [Int].Type { print("getter"); return [Int].self }
                return Array.init([1, 2])
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [4, 5, 6, 7, 14])
        #expect(results.allSatisfy { $0.severity == .error })
    }
}
