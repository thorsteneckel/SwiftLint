@testable import SwiftLintBuiltInRules
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct CommentSentenceCapitalizationRuleTests {
    @Test
    func checksConfiguredProseInLineAndBlockComments() throws {
        let options: [String: Any] = ["language": "de", "allowed_starts": ["wir"]]
        let config = try #require(makeConfig(options, CommentSentenceCapitalizationRule.identifier))
        let example = Example(code: """
            // diese Funktion prüft
            // alle Werte.
            // wir prüfen die Daten.
            // this reads the value.
            /* gibt den Wert zurück. */
            // ~~~
            // die Werte sind stabil.
            // ~~~
            // das Lesen ist abgeschlossen.
            """)
        #expect(violations(example, config: config).compactMap(\.location.line) == [1, 5, 9])
    }
}
