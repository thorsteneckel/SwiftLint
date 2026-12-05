@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DocCUnmatchedParameterTests {
    @Test(arguments: [
        "/// - Parameter other: A number.\nfunc work(value: Int) {}",
        "/// - Parameter Value: A number.\nfunc work(value: Int) {}",
        "struct Box {\n/// - Parameter missing: A count.\nfunc update(count: Int) {}\n}",
        "/// - Parameter missing: A number.\nfunc work(value: Int) -> Int { value }",
    ])
    func reportsUnmatchedAttachedName(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(DocCUnmatchedSingleParameterRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "/// - Parameter value: A number.\nfunc work(value: Int) {}",
        "/// Summary.\nfunc work(value: Int) {}",
        "/// - Parameter other: A number.\nfunc work() {}",
        "/// - Parameter other: A number.\nfunc work(_ value: Int) {}",
        "/// - Parameter other: A number.\nfunc work(label value: Int) {}",
        "/// - Parameter other: A number.\nfunc work(value: Int, count: Int) {}",
        "/// - Parameter other: A number.\nfunc work(value: Int = 0) {}",
        "/// - Parameter other: A number.\nfunc work(value: Int...) {}",
        "/// - Parameter other: A number.\nfunc work(value: [Int]) {}",
        "/// - Parameter other: A number.\nfunc work(value: Int,) {}",
        "/// - Parameter other: A number.\nfunc work(/* note */ value: Int) {}",
        "/// - Parameter other: A number.\nfunc work(value: /* note */ Int) {}",
        "/// - Parameter other: A number.\nfunc work<T>(value: T) {}",
        "/// - Parameter other: A number.\nfunc work(value: inout Int) {}",
        "/// - Parameter other: A number.\nfunc work(value: @escaping () -> Void) {}",
        "/// - Parameter other: A number.\nfunc work(café: Int) {}",
        "/// - Parameter café: A number.\nfunc work(value: Int) {}",
        "/// - Parameter other: `value`.\nfunc work(value: Int) {}",
        "/// - Parameter other: café.\nfunc work(value: Int) {}",
        "/// - Parameter other: \nfunc work(value: Int) {}",
        "/// - Parameter _: A number.\nfunc work(value: Int) {}",
        "/// Summary.\n/// - Parameter other: A number.\nfunc work(value: Int) {}",
        "/// - Parameter other: A number.\n/// Details.\nfunc work(value: Int) {}",
        "/// - Parameter other: A number.\n\nfunc work(value: Int) {}",
        "/// - Parameter other: A number.\n// Separate note.\nfunc work(value: Int) {}",
        "/** Description. */\n/// - Parameter other: A number.\nfunc work(value: Int) {}",
        "// - Parameter other: A number.\nfunc work(value: Int) {}",
        "/// - Parameter other: A number.\n@MainActor func work(value: Int) {}",
        "@MainActor struct Box {\n/// - Parameter other: A number.\nfunc work(value: Int) {}\n}",
        "#if DEBUG\n/// - Parameter other: A number.\nfunc work(value: Int) {}\n#endif",
        "func outer() {\n/// - Parameter other: A number.\nfunc work(value: Int) {}\n}",
        "let value = #example({\n/// - Parameter other: A number.\nfunc work(value: Int) {}\n})",
        "/// - Parameter other: A number.\nfunc work(",
    ])
    func skipsOtherOrAmbiguousForms(source: String) {
        #expect(DocCUnmatchedSingleParameterRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func triviaIsAttachedToEachFunctionSeparately() {
        let source = """
        /// - Parameter missing: A number.
        func first(value: Int) {}
        // Separate note.
        /// - Parameter absent: A number.
        func second(count: Int) {}
        """
        let result = DocCUnmatchedSingleParameterRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 4])
    }

    @Test
    func reportsPositionAfterUnicodeOnCRLFSource() {
        let source = "// 😀\r\n/// - Parameter other: A number.\r\nfunc work(value: Int) {}"
        let result = DocCUnmatchedSingleParameterRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 1)
    }

    @Test
    func checksFunctionsContainingConditionalCompilationAndMacros() {
        let source = """
        /// - Parameter other: A number.
        func first(value: Int) {
        #if DEBUG
        work()
        #endif
        }
        /// - Parameter absent: A number.
        func second(count: Int) { #example() }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = DocCUnmatchedSingleParameterRule().validate(file: file)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 7])
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try DocCUnmatchedSingleParameterRule(configuration: ["severity": "error"])
        let source = "/// - Parameter other: A number.\nfunc work(value: Int) {}"
        #expect(rule.validate(file: SwiftLintFile(contents: source)).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: DocCUnmatchedSingleParameterRule.identifier)) {
            try DocCUnmatchedSingleParameterRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        // Header
        /// - Parameter missing: A number.
        func first(value: Int) {}
        // swiftlint:disable docc_unmatched_single_parameter
        /// - Parameter missing: A number.
        func disabled(value: Int) {}
        // swiftlint:enable docc_unmatched_single_parameter
        /// - Parameter missing: A number.
        func last(value: Int) {}
        """
        let config = try #require(makeConfig(nil, DocCUnmatchedSingleParameterRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 8])
    }

    @Test
    func lineScopedCommandsApplyAtTheDocumentationLine() throws {
        let source = """
        // swiftlint:disable:next docc_unmatched_single_parameter
        /// - Parameter missing: A number.
        func first(value: Int) {}
        /// - Parameter missing: A number.
        func second(value: Int) {} // swiftlint:disable:this docc_unmatched_single_parameter
        """
        let config = try #require(makeConfig(nil, DocCUnmatchedSingleParameterRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 1)
        #expect(result.compactMap(\.location.line).sorted() == [4])
    }
}
