@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct InvalidatedArrayLoopIndexRuleTests {
    @Test
    func usesTheSelectedSubscriptForMutableStorage() throws {
        let config = try #require(makeConfig(nil, InvalidatedArrayLoopIndexRule.identifier))
        let file = Example(code: """
            extension Array where Element == Int {
                subscript(index: Int) -> Int { get { 42 } set {} }
            }
            func inspect(_ values: inout [Int]) {
                for index in values.indices {
                    values.removeAll()
                    _ = values[index]
                }
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
