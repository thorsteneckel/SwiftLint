@testable import SwiftLintBuiltInRules
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DocCSummaryCapitalizationRuleTests {
    @Test
    func usesTheChosenLanguageAndPermittedOpenings() throws {
        let options: [String: Any] = ["language": "de", "allowed_starts": ["liefert"]]
        let config = try #require(makeConfig(options, DocCSummaryCapitalizationRule.identifier))
        let example = Example(code: """
            /// diese Funktion liest Daten.
            func daten() {}
            /// liefert die Werte.
            func werte() {}
            /// this returns the values.
            func values() {}
            /**
             * lädt die Daten.
             */
            struct Speicher {}
            """)
        #expect(violations(example, config: config).compactMap(\.location.line) == [1, 8])
    }
}
