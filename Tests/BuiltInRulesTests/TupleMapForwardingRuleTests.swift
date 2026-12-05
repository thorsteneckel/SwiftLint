@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct TupleMapForwardingRuleTests {
    @Test
    func checksResolvedTupleArityAndOrder() throws {
        let config = try #require(makeConfig(nil, TupleMapForwardingRule.identifier))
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
                let callback: (Int, Int) -> Int = { sum($0, plus: $1) }
                _ = [1, 2].map { usePair(($0, $0)) }
                _ = pairs.filter { $0.0 != $0.1 }
                _ = callback(1, 2)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4, 5, 6, 10])
    }
}
