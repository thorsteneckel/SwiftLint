@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct PreferRawStringForQuotesRuleTests {
    @Test
    func ignoresExampleInsideValidRawString() {
        let source = ##"let example = #"let text = "say \"hello\"""#"##
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(PreferRawStringForQuotesRule().validate(file: file).isEmpty)
    }

    @Test(arguments: [
        (#"let s = "\"hello\"""#, true),
        (##"let s = "\"#\"""##, false),
        (##"let s = "\"#\"\"\"""##, true),
        (#"let s = "\"a\" \\ \"b\"""#, false),
        (#"let s = "\"hello\" \(name)""#, false),
        (#"let s = "\"""#, false),
    ])
    func checksTheDelimiterCostAndEscapeSemantics(source: String, expected: Bool) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(PreferRawStringForQuotesRule().validate(file: file).count == (expected ? 1 : 0))
    }
}
