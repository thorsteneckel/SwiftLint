@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct GenericSelfReturnRuleTests {
    @Test
    func verifiesGenericIdentityAndTheSelectedFactoryAtEachCall() throws {
        let config = try #require(makeConfig(nil, GenericSelfReturnRule.identifier))
        let file = Example(code: """
            private final class Token {
                func identity<T: Token>() -> T { self as! T }
                func fresh<T: Token>(_ type: T.Type) -> T { type.init() }
            }
            private func use(_ token: Token) -> (Token, Token) {
                let first: Token = token.identity()
                return (first, token.fresh(Token.self))
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3])
    }

    @Test
    func preservesDependentResultsCallableValuesAndAdditionalRequirements() throws {
        let config = try #require(makeConfig(nil, GenericSelfReturnRule.identifier))
        let file = Example(code: """
            private final class Token {
                func dependent<T: Token>() -> T { self as! T }
                func referenced<T: Token>() -> T { self as! T }
                func constrained<T: Token>() -> T where T: Equatable { self as! T }
            }
            private func preserve<R: Token>(_ value: R) -> R { value.dependent() }
            private func use(_ token: Token) -> Token {
                let function: () -> Token = token.referenced
                return function()
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
