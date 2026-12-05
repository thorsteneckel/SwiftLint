@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ComplementaryArrayFiltersRuleTests {
    @Test
    func preservesBothOrdersAndDeclinesObservablePredicates() throws {
        let config = try #require(makeConfig(nil, ComplementaryArrayFiltersRule.identifier))
        let file = Example(code: """
            import Algorithms
            func partition(_ a: [Int], _ b: [Int], _ test: (Int) -> Bool) {
                let hits = a.filter { $0 >= 4 }
                let misses = a.filter { value in value < 4 }
                print(hits, misses)
                let equal = a.filter { !($0 != 5) }
                let unequal = a.filter { $0 != 5 }
                print(unequal, equal)
                let x = a.filter(test)
                let y = a.filter { !test($0) }
                let z = b.filter { $0 >= 4 }
                print(x, y, z)
            }
            """)
        let found = violations(file, config: config, requiresFileOnDisk: true)
        #expect(found.compactMap(\.location.line) == [3, 6])
    }
}
