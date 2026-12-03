@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DocCEmptyHeadingRuleTests {
    @Test(arguments: [
        "/// ## Details\nfunc work() {}",
        "/// ## Examples 2\nprivate func work() {}",
        "struct Box {\n/// ## Details\nfunc work() {}\n}",
        "struct Outer { struct Inner {\n/// ## Details\nfunc work() {}\n} }",
    ])
    func reportsSingleAttachedHeading(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = DocCEmptyHeadingRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.severity == .warning)
    }

    @Test(arguments: [
        "/// Summary.\n/// ## Details\nfunc work() {}",
        "/// ## Details\n/// More text.\nfunc work() {}",
        "/// ## Details\n///\nfunc work() {}",
        "/// ## Details\n\nfunc work() {}",
        "/// ## Details\n// Separate note.\nfunc work() {}",
        "/** ## Details */\nfunc work() {}",
        "/** Summary. */\n/// ## Details\nfunc work() {}",
        "// ## Details\nfunc work() {}",
        "//// ## Details\nfunc work() {}",
        "/// # Details\nfunc work() {}",
        "/// ### Details\nfunc work() {}",
        "/// ## \nfunc work() {}",
        "/// ## 2 Details\nfunc work() {}",
        "/// ## Détails\nfunc work() {}",
        "/// ## Details `code`\nfunc work() {}",
        "/// ## Details \nfunc work() {}",
        "/// ## Details\n@MainActor func work() {}",
        "@MainActor struct Box {\n/// ## Details\nfunc work() {}\n}",
        "#if DEBUG\n/// ## Details\nfunc work() {}\n#endif",
        "func outer() {\n/// ## Details\nfunc inner() {}\n}",
        "if condition {\n/// ## Details\nfunc local() {}\n}",
        "do {\n/// ## Details\nfunc local() {}\n}",
        "switch value {\ncase 0:\n/// ## Details\nfunc local() {}\ndefault: break\n}",
        "if condition { struct Local {\n/// ## Details\nfunc work() {}\n} }",
        "let value = #example({\n/// ## Details\nfunc work() {}\n})",
        "/// ## Details\nfunc work(",
    ])
    func skipsOtherOrAmbiguousForms(source: String) {
        #expect(DocCEmptyHeadingRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try DocCEmptyHeadingRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "/// ## Details\nfunc work() {}")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: DocCEmptyHeadingRule.identifier)) {
            try DocCEmptyHeadingRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableNextAtTheDocumentationLine() throws {
        let source = """
        // swiftlint:disable:next docc_empty_heading
        /// ## Disabled
        func disabled() {}
        /// ## Enabled
        func enabled() {} // swiftlint:disable:this docc_empty_heading
        """
        let config = try #require(makeConfig(nil, DocCEmptyHeadingRule.identifier, skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 4)
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        /// ## First
        func first() {}
        // swiftlint:disable docc_empty_heading
        /// ## Disabled
        func disabled() {}
        // swiftlint:enable docc_empty_heading
        /// ## Last
        func last() {}
        """
        let config = try #require(makeConfig(nil, DocCEmptyHeadingRule.identifier, skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 7])
    }
}
