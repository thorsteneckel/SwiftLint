@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ArgumentlessMacroParenthesesRuleTests {
    @Test
    func checksTheSystemObservationMacroInBothProfiles() throws {
        let file = Example(code: """
            import Observation
            @available(macOS 14, iOS 17, tvOS 17, watchOS 10, *)
            @Observable()
            final class First { var value = 1 }
            @available(macOS 14, iOS 17, tvOS 17, watchOS 10, *)
            @Observation.Observable
            final class Second { var value = 2 }
            """)
        let plain = try #require(makeConfig(nil, ArgumentlessMacroParenthesesRule.identifier))
        let parens = try #require(makeConfig(["prefer_parentheses": true], ArgumentlessMacroParenthesesRule.identifier))
        #expect(violations(file, config: plain, requiresFileOnDisk: true).compactMap(\.location.line) == [3])
        #expect(violations(file, config: parens, requiresFileOnDisk: true).compactMap(\.location.line) == [6])
    }
}
