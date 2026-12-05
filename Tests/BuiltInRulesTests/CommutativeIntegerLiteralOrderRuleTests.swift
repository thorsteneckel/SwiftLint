@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct CommutativeIntegerLiteralOrderRuleTests {
    @Test
    func resolvesWrappingAdditionForAnImmutableLocal() throws {
        let config = try #require(makeConfig(nil, CommutativeIntegerLiteralOrderRule.identifier))
        let file = Example(code: """
            func advance(_ seed: UInt8) -> UInt8 {
                let current = seed
                return 0xFE &+ current
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == 1)
    }
}
