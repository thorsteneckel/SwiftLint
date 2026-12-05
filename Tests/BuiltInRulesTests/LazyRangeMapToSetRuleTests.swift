import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct LazyRangeMapToSetRuleTests {
    @Test
    func resolvesTheSetInitializerAndLazyMapWithKnownRangeSize() throws {
        let config = try #require(makeConfig(["severity": "error"], "lazy_range_map_to_set"))
        let code = """
            let a: Set<Int> = Set((0..<4096).map { $0 &* 2 })
            let b = Set((-4095...0).map { $0 })
            let c = Set((0...4094).map { $0 ^ 3 })
            let d = Set((0..<4096).map { $0 & 255 })
            let e = Set((0..<4096).map { value in print(value); return value })
            let f = Set((0..<4096).lazy.map { $0 })
            """
        let findings = violations(Example(code: code), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [1, 2, 4])
        #expect(findings.allSatisfy { $0.severity == .error })
    }

    @Test
    func respectsTheConfiguredMinimumAndPreservesCaptures() throws {
        let config = try #require(makeConfig(["minimum_count": 8], "lazy_range_map_to_set"))
        let code = """
            let mask = 10
            let a = Set((0..<8).map { $0 })
            let b = Set((0..<7).map { $0 })
            let c = Set((0..<8).map { $0 ^ mask })
            let d = Set((0..<8).map { $0 + 1 })
            """
        let findings = violations(Example(code: code), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2])
    }

    @Test
    func keepsAnInitializerSpecializedForTheProposedLazyInput() throws {
        let config = try #require(makeConfig(nil, "lazy_range_map_to_set"))
        let code = """
            extension Set where Element == Int {
                init(_ input: LazyMapSequence<Range<Int>, Int>) { self = [] }
            }
            let values: Set<Int> = Set((0..<8192).map { $0 &* 2 })
            """
        #expect(violations(Example(code: code), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
