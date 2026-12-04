@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ContextualEmptyInitializerRuleTests {
    @Test
    func keepsASpecializedEmptyInitializer() throws {
        let config = try #require(makeConfig(nil, ContextualEmptyInitializerRule.identifier))
        let file = Example(code: """
            extension Array where Element == Int {
                init() { self = [42] }
            }
            let custom: [Int] = .init()
            let ordinary: [String] = .init()
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == 1)
    }
}
