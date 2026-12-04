@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct GroupedMultilineClosureChainRuleTests {
    @Test
    func keepsASpecializedPipelineCall() throws {
        let config = try #require(makeConfig(nil, GroupedMultilineClosureChainRule.identifier))
        let file = Example(code: """
            extension Array where Element == Int {
                func arranged() -> [Int] { self }
            }
            func ordered(_ items: [Int]) -> [Int] {
                (items.map { value in
                    value + 1
                }).filter { value in
                    value > 0
                }
                .arranged().map { $0 * 2 }
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
