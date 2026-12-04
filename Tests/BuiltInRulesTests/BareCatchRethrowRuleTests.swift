@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct BareCatchRethrowRuleTests {
    @Test(arguments: [
        "func f() throws { do { try work() } catch { throw error } }",
        "func f() async throws { do { try await work() } catch { throw error } }",
        "func f() throws { do { let value = try work(); consume(value) } catch { throw error } }",
    ])
    func reportsTheSelectedWrittenForm(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = BareCatchRethrowRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.severity == .warning)
    }

    @Test(arguments: [
        "func f() throws { do { try work() } catch let failure { throw failure } }",
        "func f() throws { do { try work() } catch let error { throw error } }",
        "func f() throws { do { try work() } catch where acceptable(error) { throw error } }",
        "func f() throws { do throws(Failure) { try work() } catch { throw error } }",
        "func f() throws { do { try work() } catch Specific.failed { throw error } catch { throw error } }",
        "func f() throws { do { try work() } catch { throw other } }",
        "func f() throws { do { try work() } catch { throw (error) } }",
        "func f() throws { do { try work() } catch { throw self.error } }",
        "func f() throws { do { try work() } catch { log(error); throw error } }",
        "func f() throws { do { try work() } catch { let error = other; throw error } }",
        "func f() throws { do { try work() } catch { defer { log() }; throw error } }",
        "func f() throws { do { try work() } catch { /* intentional */ throw error } }",
        "func f() throws { do { try work() /* context */ } catch { throw error } }",
        "@MainActor func f() throws { do { try work() } catch { throw error } }",
        "func f() throws { #example({ do { try work() } catch { throw error } }) }",
        "#if DEBUG\nfunc f() throws { do { try work() } catch { throw error } }\n#endif",
        "func f() throws { do {\n#if DEBUG\ntry work()\n#endif\n} catch { throw error } }",
        "func f() throws { do {\n#sourceLocation(file: \"generated.swift\", line: 42)\n" +
            "try work()\n#sourceLocation()\n} catch { throw error } }",
        "func f() throws { label: do { try work() } catch { throw error } }",
        "func f() throws { do { try work() } catch { throw error",
    ])
    func skipsOutsideTheSelectedScope(source: String) {
        #expect(BareCatchRethrowRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksNestedDoStatementsIndependently() {
        let source = """
        func f() throws {
            do {
                do { try work() } catch { throw error }
            } catch { recover(error) }
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = BareCatchRethrowRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
    }

    @Test
    func unrelatedConditionalBlockDoesNotSuppressAnEligibleDo() {
        let source = "#if DEBUG\nlet flag = true\n#endif\n" +
            "func f() throws { do { try work() } catch { throw error } }"
        let result = BareCatchRethrowRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 4)
    }

    @Test
    func siblingSourceLocationDirectiveDoesNotSuppressAnEligibleDo() throws {
        let source = """
        func f() throws {
        #sourceLocation(file: "generated.swift", line: 42)
            do { try work() } catch { throw error }
        #sourceLocation()
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let function = try #require(file.syntaxTree.statements.first?.item.as(FunctionDeclSyntax.self))
        let items = try #require(function.body?.statements)
        #expect(items.count == 3)
        #expect(items.first?.item.is(PoundSourceLocationSyntax.self) == true)
        #expect(items.dropFirst().first?.item.is(DoStmtSyntax.self) == true)
        #expect(BareCatchRethrowRule().validate(file: file).count == 1)
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() {
        let source = "// header\r\nfunc f() throws { let emoji = \"😀\"; " +
            "do { try work() } catch { throw error } }\r\n"
        let result = BareCatchRethrowRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 55)
    }

    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "func f() throws { do { try work() } catch { throw error } }")
        let rule = try BareCatchRethrowRule(configuration: ["severity": "error"])
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: BareCatchRethrowRule.identifier)) {
            try BareCatchRethrowRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func first() throws { do { try work() } catch { throw error } }
        // swiftlint:disable bare_catch_rethrow
        func disabled() throws { do { try work() } catch { throw error } }
        // swiftlint:enable bare_catch_rethrow
        func last() throws { do { try work() } catch { throw error } }
        """
        let config = try #require(makeConfig(nil, BareCatchRethrowRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
