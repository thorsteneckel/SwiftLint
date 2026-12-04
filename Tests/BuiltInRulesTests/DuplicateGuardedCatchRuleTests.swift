@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DuplicateGuardedCatchRuleTests {
    @Test
    func respectsCustomPatternMatching() throws {
        let config = try #require(makeConfig(nil, DuplicateGuardedCatchRule.identifier))
        let file = Example(code: """
            func ~= (_ pattern: Int, _ value: Int) -> Bool { Bool.random() }
            enum E: Error { case code(Int) }
            func f(_ n: Int) throws {
                do { throw E.code(n) } catch E.code(1) {} catch E.code(1) {}
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
