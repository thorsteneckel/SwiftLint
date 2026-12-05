@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct CatchOnlyTestAssertionRuleTests {
    @Test(arguments: [
        "@Test func check() { do { try work() } catch { #expect(error is Failure) } }",
        "@Test func check() { let x = 1; do { try work(x) } catch { #expect(error is Failure) } }",
        """
        @Test func check() {
            let flag = true; let rate = 1.5; let name = "hi"
            do { try work() } catch { #expect(error is Failure) }
        }
        """,
        "@Test(\"name\") func check() { do { try worker.run(1) } catch { #expect(error is Failure, \"detail\") } }",
        "@Test func check() async { do { try await worker.run() } catch { #expect(error is Failure) } }",
    ])
    func reportsSelectedForms(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = CatchOnlyTestAssertionRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.severity == .warning)
    }

    @Test(arguments: [
        "func check() { do { try work() } catch { #expect(error is Failure) } }",
        "@Test func check() { do { try? work() } catch { #expect(error is Failure) } }",
        "@Test func check() { do { try! work() } catch { #expect(error is Failure) } }",
        "@Test func check() async { do { await try work() } catch { #expect(error is Failure) } }",
        "@Test func check() { do { try (work()) } catch { #expect(error is Failure) } }",
        "@Test func check() { do { let value = try work() } catch { #expect(error is Failure) } }",
        """
        @Test func check() { do { try work(); Issue.record("Expected failure") } catch { #expect(error is Failure) } }
        """,
        "@Test func check() { do { try work() } catch { #expect(error is Failure); verify() } }",
        "@Test func check() { do { try work() } catch { #expect(error is Failure) }; verify() }",
        "@Test func check() { defer { verify() }; do { try work() } catch { #expect(error is Failure) } }",
        "@Test func check() { let value = setup(); do { try work() } catch { #expect(error is Failure) } }",
        "@Test func check() { let value: Custom = 1; do { try work() } catch { #expect(error is Failure) } }",
        "@Test func check() { var value = 1; do { try work() } catch { #expect(error is Failure) } }",
        "@Test func check() { let first = 1, second = 2; do { try work() } catch { #expect(error is Failure) } }",
        "@Test func check() { let (a, b) = (1, 2); do { try work() } catch { #expect(error is Failure) } }",
        "@Test func check() { let n = 1 + 2; do { try work() } catch { #expect(error is Failure) } }",
        "@Test func check() { let n = #number(); do { try work() } catch { #expect(error is Failure) } }",
        "@Test func check() { @Wrapper let n = 1; do { try work() } catch { #expect(error is Failure) } }",
        #"@Test func check() { let n = "value: \(setup())"; do { try work() } catch { #expect(error is Failure) } }"#,
        "@Test func check() {\n#if DEBUG\nlet n = 1\n#endif\ndo { try work() } catch { #expect(error is Failure) }\n}",
        """
        @Test func check() {
            let n = 1
            do { try work(); Issue.record("Expected failure") } catch { #expect(error is Failure) }
        }
        """,
        "@Test func check() { do { try work() } catch let e as Failure { #expect(e.isValid) } }",
        "@Test func check() { do { try work() } catch where acceptable(error) { #expect(error is Failure) } }",
        "@Test func check() { do { try work() } catch First.bad { #expect(true) } catch { #expect(false) } }",
        "@Test func check() { do { try work() } catch { #expect(throws: Failure.self) { try verify() } } }",
        "@Test func check() { do { try work() } catch { #require(error is Failure) } }",
        "@Test func check() { do { try work() } catch { #expect { error is Failure } } }",
        "@Test func check() { let action = { do { try work() } catch { #expect(error is Failure) } }; action() }",
        "let text = \"@Test func check() { do { try work() } catch { #expect(error is Failure) } }\"",
    ])
    func skipsOutsideTheSelectedScope(source: String) {
        let result = CatchOnlyTestAssertionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.isEmpty)
    }

    @Test
    func reportsTheCatchAfterLiteralSetup() {
        let source = """
        @Test func check() {
            let value = 42
            do { try work(value) } catch { #expect(error is Failure) }
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = CatchOnlyTestAssertionRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
        #expect(result.first?.location.character == 28)
    }

    @Test
    func checksNestedTestFunctionsIndependently() {
        let source = """
        func outer() {
            @Test func inner() { do { try work() } catch { #expect(error is Failure) } }
        }
        """
        let result = CatchOnlyTestAssertionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
    }

    @Test
    func writtenNamesAreNotResolved() {
        let source = """
        @Test func check() { do { try operationRecordingItsOwnFailure() } catch { #expect(error is Failure) } }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(CatchOnlyTestAssertionRule().validate(file: file).count == 1)
    }

    @Test
    func skipsMalformedFunction() {
        let file = SwiftLintFile(contents: "@Test func check() { do { try work() } catch { #expect(error is ) } }")
        #expect(file.syntaxTree.hasError)
        #expect(CatchOnlyTestAssertionRule().validate(file: file).isEmpty)
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() {
        let source = "// header\r\nlet emoji = \"😀\"; @Test func check() { " +
            "do { try work() } catch { #expect(error is Failure) } }\r\n"
        let result = CatchOnlyTestAssertionRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 58)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try CatchOnlyTestAssertionRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: """
        @Test func check() { let value = 1; do { try work() } catch { #expect(error is E) } }
        """)
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: CatchOnlyTestAssertionRule.identifier)) {
            try CatchOnlyTestAssertionRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        @Test func first() { do { try work() } catch { #expect(error is E) } }
        // swiftlint:disable test_catch_assertion_without_expected_error
        @Test func ignored() { let value = 1; do { try work() } catch { #expect(error is E) } }
        // swiftlint:enable test_catch_assertion_without_expected_error
        @Test func last() { do { try work() } catch { #expect(error is E) } }
        """
        let config = try #require(makeConfig(nil, CatchOnlyTestAssertionRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
