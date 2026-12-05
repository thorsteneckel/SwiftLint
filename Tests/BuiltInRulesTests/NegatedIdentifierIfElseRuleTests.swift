@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct NegatedIdentifierIfElseRuleTests {
    @Test(arguments: [
        "if !ready { wait() } else { work() }",
        "if !`class` { wait() } else { work() }",
        "let result = if !ready { 1 } else { 2 }",
        "if !ready { /* keep */ wait() } else { /* keep */ work() }",
        "if a {} else { if !ready {} else {} }",
    ])
    func reportsSelectedForms(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(NegatedIdentifierIfElseRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "if ready {} else {}",
        "if !ready {}",
        "if !ready {} else if other {} else {}",
        "if ready {} else if !other {} else {}",
        "if first {} else if !second {} else if !third {} else {}",
        "if !(ready) {} else {}",
        "if !state.ready {} else {}",
        "if !check() {} else {}",
        "if !ready, enabled {} else {}",
        "if let value = optional {} else {}",
        "if !!ready {} else {}",
        "guard !ready else { return }",
        "let text = \"if !ready {} else {}\"",
    ])
    func ignoresOtherForms(source: String) {
        #expect(NegatedIdentifierIfElseRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func doesNotAssumeThePrefixOperatorIsStandardBoolNegation() {
        let source = """
        struct Flag {}
        prefix func ! (value: Flag) -> Bool { true }
        func f(_ flag: Flag) { if !flag {} else {} }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(NegatedIdentifierIfElseRule().validate(file: file).count == 1)
    }

    @Test
    func reportsAfterEmojiOnCRLFLine() {
        let source = "// header\r\nlet emoji = \"😀\"; if !ready {} else {}\r\n"
        let result = NegatedIdentifierIfElseRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 22)
    }

    @Test
    func checksAllConditionalBranches() {
        let source = "#if FIRST\nif !a {} else {}\n#else\nif !b {} else {}\n#endif"
        let result = NegatedIdentifierIfElseRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
    }

    @Test
    func skipsMalformedIf() {
        let file = SwiftLintFile(contents: "if !ready { let value = } else {}")
        #expect(file.syntaxTree.hasError)
        #expect(NegatedIdentifierIfElseRule().validate(file: file).isEmpty)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try NegatedIdentifierIfElseRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "if !ready {} else {}")
        #expect(rule.validate(file: file).first?.severity == .error)
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        if !first {} else {}
        // swiftlint:disable negated_identifier_if_else
        if !disabled {} else {}
        // swiftlint:enable negated_identifier_if_else
        if !last {} else {}
        """
        let config = try #require(makeConfig(nil, NegatedIdentifierIfElseRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
