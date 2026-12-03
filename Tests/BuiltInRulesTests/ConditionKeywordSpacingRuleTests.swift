@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ConditionKeywordSpacingRuleTests {
    @Test(arguments: [
        "if  ready {}",
        "if   ready {}",
        "if\tready {}",
        "guard  ready else { return }",
        "while \tready { break }",
        "if  let value = optional {}",
        "if  !ready {}",
        "if first {} else if  second {}",
        "@MainActor func f() { if  ready {} }",
        "@MainActor struct S { func f() { guard  ready else { return } } }",
        "let work = { @MainActor in while  ready { break } }",
        "if  ready, #available(macOS 14, *) {}",
        "if  ready, #predicate() {}",
        "if  let item = #example(), item != nil {}",
        "if  ready && #predicate() {}",
    ])
    func reportsHorizontalGaps(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(ConditionKeywordSpacingRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "if ready {}",
        "guard ready else { return }",
        "while ready { break }",
        "if\n    ready {}",
        "if\r\n    ready {}",
        "if /* explanation */ ready {}",
        "if  (ready) {}",
        "if  #available(macOS 14, *) {}",
        "if  #predicate() {}",
        "let work = #example({ if  ready {} })",
        "@Feature({ if  ready {} }) func f() {}",
        "if  (a || b) && c {}",
        "repeat {} while  ready",
        "let text = \"if  ready\"",
    ])
    func skipsExcludedForms(source: String) {
        #expect(ConditionKeywordSpacingRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func skipsMalformedCondition() {
        let file = SwiftLintFile(contents: "if  ready {")
        #expect(file.syntaxTree.hasError)
        #expect(ConditionKeywordSpacingRule().validate(file: file).isEmpty)
    }

    @Test
    func checksAllConditionalBranches() {
        let source = "@MainActor func f() {\n#if FIRST\nif  first {}\n#else\nwhile  second {}\n#endif\n}"
        let result = ConditionKeywordSpacingRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [3, 5])
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLF() {
        let source = "// header\r\nlet emoji = \"😀\"; if  ready {}\r\n"
        let result = ConditionKeywordSpacingRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 23)
    }

    @Test
    func severityAndInvalidConfiguration() throws {
        let rule = try ConditionKeywordSpacingRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "if  ready {}")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: ConditionKeywordSpacingRule.identifier)) {
            try ConditionKeywordSpacingRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        @MainActor func first() { if  ready {} }
        // swiftlint:disable condition_keyword_spacing
        @MainActor func ignored() { if  ready {} }
        // swiftlint:enable condition_keyword_spacing
        @MainActor func last() { while  ready { break } }
        """
        let config = try #require(makeConfig(nil, ConditionKeywordSpacingRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
