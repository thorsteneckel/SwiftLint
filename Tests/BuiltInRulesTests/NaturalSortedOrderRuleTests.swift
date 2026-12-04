@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct NaturalSortedOrderRuleTests {
    @Test
    func checksTheParameterlessMethodAndKeepsProjections() throws {
        let config = try #require(makeConfig(nil, NaturalSortedOrderRule.identifier))
        let file = Example(code: """
            extension Array where Element == Int { func sorted() -> [Int] { self } }
            func sort(_ numbers: [Int], _ names: [String]) {
                _ = numbers.sorted { $0 < $1 }
                _ = names.sorted { a, b in a < b }
                _ = names.sorted { a, b in b < a }
                _ = names.sorted { $0.count < $1.count }
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4])
    }
}
