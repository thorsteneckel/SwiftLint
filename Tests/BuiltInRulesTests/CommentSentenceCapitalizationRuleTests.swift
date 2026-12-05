@testable import SwiftLintBuiltInRules
import SwiftLintCore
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

    @Test
    func directivesSeparateProseAndDoNotMaskDisableCommands() throws {
        let source = "// swiftlint:disable:next comment_sentence_capitalization\n// this reads the value."
        let file = SwiftLintFile(contents: source)
        #expect(CommentSentenceCapitalizationRule().validate(file: file).compactMap(\.location.line) == [2])
        let config = try #require(makeConfig(nil, CommentSentenceCapitalizationRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func unrelatedDirectiveDoesNotHideTheFollowingSentence() {
        let source = "// swiftlint:disable force_cast\n// this reads the value."
        let result = CommentSentenceCapitalizationRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.compactMap(\.location.line) == [2])
    }
}
