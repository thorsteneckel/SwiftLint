@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UnqualifiedPrintCallRuleTests {
    @Test(arguments: [
        "func f() { print(message) }",
        "func main() { print(\"CLI output\") }",
        "let action = { print(value) }",
        "struct S { init() { print(value) } }",
        "class S { deinit { print(message) } }",
        "struct S { var value: Int { get { print(message); return 1 } } }",
        "struct S { var value: Int { get { 1 } set { print(newValue) } } }",
        "func f() { /* explanation */ print(message) }",
        "func f() { print(#example()) }",
    ])
    func reportsSelectedWrittenForms(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(UnqualifiedPrintCallRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "print(\"top-level script output\")",
        "func f() { Swift.print(message) }",
        "func f() { logger.print(message) }",
        "func f() { print() }",
        "func f() { print(first, second) }",
        "func f() { print(message, terminator: \"\") }",
        "func f() { print(message, to: &stream) }",
        "func f() { print(message,) }",
        "func f() { print(message) { work() } }",
        "func f() { debugPrint(message) }",
        "func f() { let value = print(message) }",
        "@MainActor func f() { print(message) }",
        "@Example struct S { func f() { print(message) } }",
        "let action = { @MainActor in print(message) }",
        "func f() { #example({ print(message) }) }",
        "func f() { let text = \"print(message)\" }",
        "func f() { print(message",
    ])
    func skipsOutsideTheSelectedScope(source: String) {
        #expect(UnqualifiedPrintCallRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func writtenNameDoesNotProveStandardSymbolResolution() {
        let source = """
        func f() {
            func print(_ value: String) {}
            print(\"shadowed\")
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(UnqualifiedPrintCallRule().validate(file: file).count == 1)
    }

    @Test
    func checksAllConditionalBranches() {
        let source = "func f() {\n#if FIRST\nprint(first)\n#else\nprint(second)\n#endif\n}"
        let result = UnqualifiedPrintCallRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [3, 5])
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() {
        let source = "// header\r\nfunc f() { let emoji = \"😀\"; print(\"hello\") }\r\n"
        let result = UnqualifiedPrintCallRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 30)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try UnqualifiedPrintCallRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "func f() { print(message) }")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: UnqualifiedPrintCallRule.identifier)) {
            try UnqualifiedPrintCallRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func first() { print(first) }
        // swiftlint:disable unqualified_print_call
        func disabled() { print(disabled) }
        // swiftlint:enable unqualified_print_call
        func last() { print(last) }
        """
        let config = try #require(makeConfig(nil, UnqualifiedPrintCallRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
