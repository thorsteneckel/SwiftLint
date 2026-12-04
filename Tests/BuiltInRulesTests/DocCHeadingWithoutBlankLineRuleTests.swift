@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DocCHeadingWithoutBlankLineRuleTests {
    @Test(arguments: [
        "/// Summary.\n/// ## Details\nfunc work() {}",
        "/// Performs a task.\n/// ## Examples\nprivate func work() {}",
        "struct Box {\n/// Summary.\n/// ## Details\nfunc work() {}\n}",
    ])
    func reportsAttachedTwoLineGroup(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(DocCHeadingWithoutBlankLineRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "/// Summary.\n///\n/// ## Details\nfunc work() {}",
        "/// Summary.\n\n/// ## Details\nfunc work() {}",
        "/// Summary.\n// Separate note.\n/// ## Details\nfunc work() {}",
        "/// Summary.\n/// ## Details\n/// More text.\nfunc work() {}",
        "/** Documentation. */\n/// Summary.\n/// ## Details\nfunc work() {}",
        "// Summary.\n// ## Details\nfunc work() {}",
        "/// Summary.\n/// # Details\nfunc work() {}",
        "/// Summary.\n/// ### Details\nfunc work() {}",
        "/// Summary.\n/// ## \nfunc work() {}",
        "/// Summary.\n///   ## Details\nfunc work() {}",
        "/// - Summary.\n/// ## Details\nfunc work() {}",
        "/// 1. First item\n/// ## Details\nfunc work() {}",
        "/// 2) Next item\n/// ## Details\nfunc work() {}",
        "/// 2024 summary\n/// ## Details\nfunc work() {}",
        "/// ```swift\n/// ## Details\nfunc work() {}",
        "/// Summary with `code`.\n/// ## Details\nfunc work() {}",
        "/// Summary.\n/// ## café\nfunc work() {}",
        "/// Summary.  \n/// ## Details\nfunc work() {}",
        "/// Summary.\n/// ## Details\n@MainActor func work() {}",
        "@MainActor struct Box {\n/// Summary.\n/// ## Details\nfunc work() {}\n}",
        "#if DEBUG\n/// Summary.\n/// ## Details\nfunc work() {}\n#endif",
        "func outer() {\n/// Summary.\n/// ## Details\nfunc work() {}\n}",
        "let value = #example({\n/// Summary.\n/// ## Details\nfunc work() {}\n})",
        "/// Summary.\n/// ## Details\nfunc work(",
    ])
    func skipsOtherOrAmbiguousForms(source: String) {
        #expect(DocCHeadingWithoutBlankLineRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func triviaIsAttachedToEachFunctionSeparately() {
        let source = """
        /// First summary.
        /// ## First details
        func first() {}
        // Separate note.
        /// Second summary.
        /// ## Second details
        func second() {}
        """
        let result = DocCHeadingWithoutBlankLineRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 6])
    }

    @Test
    func reportsPositionAfterUnicodeOnCRLFSource() {
        let source = "// 😀\r\n/// Summary.\r\n/// ## Details\r\nfunc work() {}"
        let result = DocCHeadingWithoutBlankLineRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
        #expect(result.first?.location.character == 1)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try DocCHeadingWithoutBlankLineRule(configuration: ["severity": "error"])
        let source = "/// Summary.\n/// ## Details\nfunc work() {}"
        #expect(rule.validate(file: SwiftLintFile(contents: source)).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: DocCHeadingWithoutBlankLineRule.identifier)) {
            try DocCHeadingWithoutBlankLineRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        /// First summary.
        /// ## First details
        func first() {}
        // swiftlint:disable docc_heading_without_blank_line
        /// Disabled summary.
        /// ## Disabled details
        func disabled() {}
        // swiftlint:enable docc_heading_without_blank_line
        /// Last summary.
        /// ## Last details
        func last() {}
        """
        let config = try #require(makeConfig(nil, DocCHeadingWithoutBlankLineRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 10])
    }
}
