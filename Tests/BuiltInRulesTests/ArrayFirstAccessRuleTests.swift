import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ArrayFirstAccessRuleTests {
    @Test
    func findsEquivalentConditionals() throws {
        let config = try #require(makeConfig(["severity": "error"], "array_first_access"))
        let source = #"""
            func head(_ values: [Int]) -> Int? {
                if values.isEmpty { return nil }
                return values[0]
            }
            func branch(_ value: ContiguousArray<Int>) -> Int? {
                if !value.isEmpty { return value[0] } else { return nil }
            }
            func slice(_ values: ArraySlice<Int>) -> Int? {
                let copy = values
                return if copy.isEmpty { nil } else { copy[copy.startIndex] }
            }
            func nested(_ xs: [Int?]) -> Int?? {
                guard !xs.isEmpty else { return nil }
                return xs[xs.startIndex]
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [2, 6, 10, 13])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesEmptyInputAndOptionalDepth() throws {
        let config = try #require(makeConfig(nil, "array_first_access"))
        let source = #"""
            func required(_ xs: [Int]) -> Int { xs[0] }
            func slice(_ xs: ArraySlice<Int>) -> Int? { xs.isEmpty ? nil : xs[0] }
            func flat(_ xs: [Int?]) -> Int? { xs.isEmpty ? nil : xs[0] }
            func lifted(_ xs: [Int?]) -> Int?? { xs.isEmpty ? nil : xs[0] }
            func promoted(_ xs: [Int]) -> Int?? {
                guard !xs.isEmpty else { return nil }
                return xs[0]
            }
            func fallback(_ xs: [Int]) -> Int { xs.isEmpty ? -1 : xs[0] }
            func other(_ xs: [Int], _ ys: [Int]) -> Int? { xs.isEmpty ? nil : ys[0] }
            func effects(_ xs: [Int]) -> Int? {
                guard !xs.isEmpty else { print("empty"); return nil }
                return xs[0]
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func preservesCustomMembersAndComputedReceivers() throws {
        let config = try #require(makeConfig(nil, "array_first_access"))
        let source = #"""
            extension Array where Element == Int { var first: Int? { 42 } }
            extension Array where Element == String { var isEmpty: Bool { true } }
            struct Store {
                var computed: [Bool] { Bool.random() ? [] : [true] }
                func head() -> Bool? { computed.isEmpty ? nil : computed[0] }
            }
            func custom(_ xs: [Int]) -> Int? { xs.isEmpty ? nil : xs[0] }
            func custom(_ xs: [String]) -> String? { xs.isEmpty ? nil : xs[0] }
            func custom(_ xs: inout [Bool]) -> Bool? { xs.isEmpty ? nil : xs[0] }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
