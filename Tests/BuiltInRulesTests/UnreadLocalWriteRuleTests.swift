@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UnreadLocalWriteRuleTests {
    @Test
    func diagnosesOnlyWritesWhoseValuesCannotReachAReader() throws {
        let config = try #require(makeConfig(nil, UnreadLocalWriteRule.identifier))
        let file = Example(code: """
            func f(_ flag: Bool) -> Int {
                var value = 0
                let saved = value
                value = 1
                guard flag else { return saved }
                value = 2
                return value
            }
            """)
        let found = violations(file, config: config, requiresFileOnDisk: true)
        #expect(found.map(\.location.line) == [4])
    }

    @Test
    func keepsAssignmentsDeferredByAnInheritedResultBuilder() throws {
        let config = try #require(makeConfig(nil, UnreadLocalWriteRule.identifier))
        let file = Example(code: """
            @resultBuilder enum Delayed {
                static func buildBlock(_ parts: (() -> Int)...) -> [() -> Int] { parts }
                static func buildExpression(_ body: @autoclosure @escaping () -> Void) -> () -> Int {
                    { body(); return -1 }
                }
                static func buildExpression(_ value: Int) -> () -> Int { { value } }
            }
            protocol Recipe { @Delayed func make() -> [() -> Int] }
            struct Sample: Recipe {
                func make() -> [() -> Int] {
                    var x = 1
                    x = 2
                    x = 3
                    let saved = x
                    saved
                }
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
