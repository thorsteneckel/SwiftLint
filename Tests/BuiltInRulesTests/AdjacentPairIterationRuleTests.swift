@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct AdjacentPairIterationRuleTests {
    @Test
    func checksTheSameArrayAndSelectedPackageMethod() throws {
        let config = try #require(makeConfig(nil, AdjacentPairIterationRule.identifier))
        let file = Example(code: """
            import Algorithms
            func pairs(_ a: [Int], _ b: [Int]) {
                for (x, y) in zip(a, a.dropFirst()) { print(x, y) }
                for (x, y) in Swift.zip(a.dropLast(1), a.dropFirst(1)) { print(x, y) }
                for (x, y) in zip(a, b.dropFirst()) { print(x, y) }
                for (x, y) in zip(a, a.dropFirst(2)) { print(x, y) }
            }
            """)
        let found = violations(file, config: config, requiresFileOnDisk: true)
        #expect(found.compactMap(\.location.line) == [3, 4])
    }
}
