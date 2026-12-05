@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct AsciiDeclarationIdentifiersRuleTests {
    @Test
    func checksDeclarationAndImportNames() {
        let source = """
        import 日本語
        struct Größe {
            let höhe: Int
            func grüße(external 名: Int) {}
        }
        let 値 = 1
        let text = "Größe"
        // 日本語
        """
        let violations = AsciiDeclarationIdentifiersRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 2, 3, 4, 4, 6])
    }

    @Test
    func importsAndExceptionsCanBeConfigured() throws {
        let source = "import 日本語\nlet größe = 1"
        let rule = try AsciiDeclarationIdentifiersRule(configuration: [
            "check_imports": false,
            "allowed_identifiers": ["größe"],
        ])
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func exceptionsDistinguishCanonicallyEquivalentIdentifierSpellings() throws {
        let source = "let é = 1\nlet e\u{301} = 2"
        let file = SwiftLintFile(contents: source)
        let composed = try AsciiDeclarationIdentifiersRule(configuration: ["allowed_identifiers": ["é"]])
        let decomposed = try AsciiDeclarationIdentifiersRule(configuration: ["allowed_identifiers": ["e\u{301}"]])
        #expect(composed.validate(file: file).map(\.location.line) == [2])
        #expect(decomposed.validate(file: file).map(\.location.line) == [1])
    }

    @Test
    func severityAndInvalidConfiguration() throws {
        let file = SwiftLintFile(contents: "let größe = 1")
        let errorRule = try AsciiDeclarationIdentifiersRule(configuration: ["severity": "error"])
        #expect(AsciiDeclarationIdentifiersRule().validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: AsciiDeclarationIdentifiersRule.identifier)) {
            try AsciiDeclarationIdentifiersRule(configuration: ["allowed_identifiers": true])
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: AsciiDeclarationIdentifiersRule.identifier)) {
            try AsciiDeclarationIdentifiersRule(configuration: ["check_imports": "yes"])
        }
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        let erstes = 1
        // swiftlint:disable ascii_declaration_identifiers
        let höhe = 2
        // swiftlint:enable ascii_declaration_identifiers
        let größe = 3
        """
        let config = try #require(makeConfig(nil, AsciiDeclarationIdentifiersRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.map(\.location.line) == [5])
    }

    @Test
    func reportsUTF16Column() {
        let source = "let emoji = \"😀\"; let größe = 1"
        let violations = AsciiDeclarationIdentifiersRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.character == 23)
    }
}
