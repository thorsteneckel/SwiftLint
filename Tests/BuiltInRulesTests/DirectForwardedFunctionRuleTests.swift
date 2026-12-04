@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DirectForwardedFunctionRuleTests {
    @Test
    func checksFunctionIdentityAndForwardingOrder() throws {
        let config = try #require(makeConfig(nil, DirectForwardedFunctionRule.identifier))
        let file = Example(code: """
            func sum(_ lhs: Int, and rhs: Int) -> Int { lhs + rhs }
            func twice(_ x: Int) -> Int { x * 2 }
            func check(_ input: [Int]) {
                let add: (Int, Int) -> Int = { a, b in sum(a, and: b) }
                let mapped = input.map { return twice($0) }
                let reordered: (Int, Int) -> Int = { sum($1, and: $0) }
                let extra: (Int) -> Int = { twice($0 + 1) }
                print(add(1, 2), mapped, reordered(1, 2), extra(3))
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4, 5])
    }

    @Test
    func checksDestructuredAndProjectedTupleMembersInOrder() throws {
        let config = try #require(makeConfig(nil, DirectForwardedFunctionRule.identifier))
        let file = Example(code: """
            func sum(_ lhs: Int, plus rhs: Int) -> Int { lhs + rhs }
            func usePair(_ pair: (Int, Int)) -> Int { pair.0 + pair.1 }
            func check(_ pairs: [(Int, Int)], _ triples: [(Int, Int, Int)]) {
                _ = pairs.map { a, b in sum(a, plus: b) }
                _ = pairs.map { pair in sum(pair.0, plus: pair.1) }
                _ = pairs.map { sum($0.0, plus: $0.1) }
                _ = pairs.map { sum($0.1, plus: $0.0) }
                _ = pairs.map { sum($0.0, plus: $0.0) }
                _ = triples.map { sum($0.0, plus: $0.1) }
                _ = pairs.map { usePair($0) }
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [4, 5, 6, 10])
    }
}
