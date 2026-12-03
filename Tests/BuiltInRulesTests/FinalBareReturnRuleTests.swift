@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FinalBareReturnRuleTests {
    @Test(arguments: [
        "func f() { return }",
        "func f() -> Void { return }",
        "func f() -> () { work(); return }",
        "@MainActor func f() { work(); return }",
        "@MainActor struct S { func f() { return } }",
        "func outer() { @MainActor func inner() {}; work(); return }",
        "func outer() { let action = { @Sendable in work() }; action(); return }",
        "func f() { work(); return }",
        "func f() { work(); return; }",
        "func f() { defer { work() }; return }",
        "func f() { let action = { work(); return }; action(); return }",
        "func f() async throws { try await work(); return }",
        "func f() { if ready { work() }; return }",
        "func f() { work(); return // explanation\n}",
    ])
    func reportsDirectFinalBareReturn(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(FinalBareReturnRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "func f() { if ready { return }; work() }",
        "func f() { if ready { return } }",
        "func f() -> Int? { return nil }",
        "func f() -> Void { return nil }",
        "func f() -> Other { return }",
        "func f() -> Void<Int> { return }",
        "func f() { guard ready else { return }; work() }",
        "func f() { while ready { return } }",
        "func f() { let body = { work(); return }; body() }",
        "struct S { init() { work(); return } }",
        "var value: Int { get { work(); return 1 } }",
        "func f() {\n#if DEBUG\nwork()\n#endif\nreturn\n}",
        "#if DEBUG\nfunc f() { work(); return }\n#endif",
        "func f() { #example(); return }",
        "#example({ func f() { work(); return } })",
    ])
    func ignoresOtherOrExcludedForms(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(FinalBareReturnRule().validate(file: file).isEmpty)
    }

    @Test
    func excludesFunctionsInAttributeArgumentsButReportsTheDeclaration() {
        let source = "@Example({ func hidden() { return } }) func visible() { return }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = FinalBareReturnRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.character == 57)
    }

    @Test
    func checksNestedFunctionsIndependently() {
        let source = """
        func outer() {
            func inner() { work(); return }
            work()
            return
        }
        """
        let result = FinalBareReturnRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [2, 4])
    }

    @Test
    func malformedFunctionIsSkipped() {
        let file = SwiftLintFile(contents: "func f() { let broken = ; return }")
        #expect(file.syntaxTree.hasError)
        #expect(FinalBareReturnRule().validate(file: file).isEmpty)
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() {
        let source = "// header\r\nfunc f() { let emoji = \"😀\"; return }\r\n"
        let result = FinalBareReturnRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 30)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try FinalBareReturnRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "func f() { work(); return }")
        #expect(rule.validate(file: file).first?.severity == .error)
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func first() { work(); return }
        // swiftlint:disable final_bare_return
        func disabled() { work(); return }
        // swiftlint:enable final_bare_return
        func last() { work(); return }
        """
        let config = try #require(makeConfig(nil, FinalBareReturnRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
