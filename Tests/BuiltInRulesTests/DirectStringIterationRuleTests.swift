@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DirectStringIterationRuleTests {
    @Test
    func distinguishesCharactersFromOtherStringViews() throws {
        let config = try #require(makeConfig(nil, DirectStringIterationRule.identifier))
        let file = Example(code: """
            typealias Text = String
            func read(_ text: Text) {
                for character in Swift.Array<Character>(text) { print(character) }
                for byte in Array(text.utf8) { print(byte) }
                for unit in Array(text.utf16) { print(unit) }
                for scalar in Array(text.unicodeScalars) { print(scalar) }
                let buffer = Array(text)
                for character in buffer { print(character) }
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3])
    }
}
