@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DocCSignatureSummaryTests {
    @Test(arguments: [
        "/// func work()\nfunc work() {}",
        "/// func _work42()\nfunc _work42() {}",
        "struct Box {\n/// func start()\nfunc start() {}\n}",
        "protocol Worker {\n/// func work()\nfunc work()\n}",
    ])
    func reportsExactAttachedSignature(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(DocCEmptyFunctionSignatureSummaryRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "/// func Work()\nfunc work() {}",
        "/// func other()\nfunc work() {}",
        "/// func work() runs a task.\nfunc work() {}",
        "/// `func work()`\nfunc work() {}",
        "/// func work()\n/// More details.\nfunc work() {}",
        "/// Summary.\n/// func work()\nfunc work() {}",
        "/// func work()\n\nfunc work() {}",
        "/// func work()\n// Separate note.\nfunc work() {}",
        "/** Description. */\n/// func work()\nfunc work() {}",
        "// func work()\nfunc work() {}",
        "//// func work()\nfunc work() {}",
        "/// func work()\nprivate func work() {}",
        "/// func work()\nfunc work () {}",
        "/// func work()\nfunc  work() {}",
        "/// func work()\nfunc work( ) {}",
        "/// func work()\nfunc /* explanation */ work() {}",
        "/// func work()\nfunc work(x: Int) {}",
        "/// func work()\nfunc work<T>() {}",
        "/// func work()\nfunc work() async {}",
        "/// func work()\nfunc work() throws {}",
        "/// func work()\nfunc work() -> Int { 1 }",
        "/// func café()\nfunc café() {}",
        "/// func work()\n@MainActor func work() {}",
        "@MainActor struct Box {\n/// func work()\nfunc work() {}\n}",
        "#if DEBUG\n/// func work()\nfunc work() {}\n#endif",
        "func outer() {\n/// func work()\nfunc work() {}\n}",
        "let value = #example({\n/// func work()\nfunc work() {}\n})",
        "/// func work()\nfunc work(",
    ])
    func skipsOtherOrAmbiguousForms(source: String) {
        #expect(DocCEmptyFunctionSignatureSummaryRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func triviaIsAttachedToEachFunctionSeparately() {
        let source = """
        /// func first()
        func first() {}
        // Separate note.
        /// func second()
        func second() {}
        """
        let result = DocCEmptyFunctionSignatureSummaryRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 4])
    }

    @Test
    func reportsPositionAfterUnicodeOnCRLFSource() {
        let source = "// 😀\r\n/// func work()\r\nfunc work() {}"
        let result = DocCEmptyFunctionSignatureSummaryRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 1)
    }

    @Test
    func checksFunctionsContainingConditionalCompilationAndMacros() {
        let source = """
        /// func first()
        func first() {
        #if DEBUG
        work()
        #endif
        }
        /// func second()
        func second() { #example() }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = DocCEmptyFunctionSignatureSummaryRule().validate(file: file)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 7])
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try DocCEmptyFunctionSignatureSummaryRule(configuration: ["severity": "error"])
        let source = "/// func work()\nfunc work() {}"
        #expect(rule.validate(file: SwiftLintFile(contents: source)).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: DocCEmptyFunctionSignatureSummaryRule.identifier)) {
            try DocCEmptyFunctionSignatureSummaryRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        // Header
        /// func first()
        func first() {}
        // swiftlint:disable docc_empty_function_signature_summary
        /// func disabled()
        func disabled() {}
        // swiftlint:enable docc_empty_function_signature_summary
        /// func last()
        func last() {}
        """
        let config = try #require(makeConfig(nil, DocCEmptyFunctionSignatureSummaryRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 8])
    }

    @Test
    func lineScopedCommandsApplyAtTheDocumentationLine() throws {
        let source = """
        // swiftlint:disable:next docc_empty_function_signature_summary
        /// func first()
        func first() {}
        /// func second()
        func second() {} // swiftlint:disable:this docc_empty_function_signature_summary
        """
        let config = try #require(makeConfig(nil, DocCEmptyFunctionSignatureSummaryRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 1)
        #expect(result.compactMap(\.location.line).sorted() == [4])
    }
}
