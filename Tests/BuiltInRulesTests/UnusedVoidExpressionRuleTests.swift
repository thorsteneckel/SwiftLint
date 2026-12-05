@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UnusedVoidExpressionRuleTests {
    @Test
    func reportsOnlyNonfinalStandaloneVoidLiterals() {
        let source = """
        func f() {
            ()
            consume(())
            let value = ()
            ( )
            work()
            ()
        }
        """
        let result = UnusedVoidExpressionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [2, 5])
    }

    @Test(arguments: [
        "func f() { /* intentional */ (); work() }",
        "func f() { (/* intentional */); work() }",
        "func f() { () /* intentional */; work() }",
        "func f() { (); /* intentional */ work() }",
        "func f() { () // intentional\n work() }",
        "let closure = { () in (); work() }",
        "@Example func f() { (); work() }",
        "#example({ (); work() })",
        "func f() {\n#if DEBUG\n()\nwork()\n#endif\n}",
        "func f() {\n()\n#if DEBUG\nwork()\n#endif\n}",
    ])
    func skipsDocumentedContexts(source: String) {
        #expect(UnusedVoidExpressionRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func skipsOnlyAttributedNeighbor() {
        let source = "@Example func g() { (); work() }\nfunc f() { (); work() }"
        let result = UnusedVoidExpressionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [2])
    }

    @Test
    func reportsUTF16Column() {
        let source = "func f() { let emoji = \"😀\"; (); work() }"
        let result = UnusedVoidExpressionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.character == 30)
    }

    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "func f() { (); work() }")
        let errorRule = try UnusedVoidExpressionRule(configuration: ["severity": "error"])
        #expect(UnusedVoidExpressionRule().validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: UnusedVoidExpressionRule.identifier)) {
            try UnusedVoidExpressionRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func disablesAndEnablesReporting() throws {
        let source = """
        func f() {
            (); work()
            // swiftlint:disable unused_void_expression
            (); work()
            // swiftlint:enable unused_void_expression
            (); work()
        }
        """
        let config = try #require(makeConfig(nil, UnusedVoidExpressionRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 6])
    }
}
