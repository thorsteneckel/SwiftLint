@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RestrictedLocalVariableNamesRuleTests {
    @Test
    func defaultListIsEmptyAndConfiguredNamesMatchExactly() throws {
        let file = SwiftLintFile(contents: "func f() { let foo = 1; let foobar = 2; let Foo = 3 }")
        #expect(RestrictedLocalVariableNamesRule().validate(file: file).isEmpty)
        let rule = try RestrictedLocalVariableNamesRule(configuration: ["restricted_names": ["foo"]])
        let result = rule.validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.character == 16)
    }

    @Test
    func treatsBackticksAsSourceEscaping() throws {
        let rule = try RestrictedLocalVariableNamesRule(configuration: ["restricted_names": ["foo"]])
        let file = SwiftLintFile(contents: "func f() { let `foo` = 1 }")
        #expect(rule.validate(file: file).count == 1)
        let withBackticks = try RestrictedLocalVariableNamesRule(configuration: ["restricted_names": ["`foo`"]])
        #expect(withBackticks.validate(file: file).isEmpty)
    }

    @Test
    func comparesExactUnicodeScalarSequences() throws {
        let rule = try RestrictedLocalVariableNamesRule(configuration: ["restricted_names": ["\u{E9}"]])
        let composed = SwiftLintFile(contents: "func f() { let \u{E9} = 1 }")
        let decomposed = SwiftLintFile(contents: "func f() { let e\u{301} = 1 }")
        #expect(!composed.syntaxTree.hasError)
        #expect(!decomposed.syntaxTree.hasError)
        #expect(rule.validate(file: composed).count == 1)
        #expect(rule.validate(file: decomposed).isEmpty)
    }

    @Test(arguments: [
        "let foo = 1",
        "struct S { let foo = 1 }",
        "func f(foo: Int) {}",
        "func f() { if let foo = value {} }",
        "func f() { for foo in values {} }",
        "func f() { let foo = 1, other = 2 }",
        "func f() { let _ = 1 }",
        "@MainActor func f() { let foo = 1 }",
        "let work = { @MainActor in let foo = 1 }",
        "let value = #example({ let foo = 1 })",
        "func f() { let foo = }",
    ])
    func skipsExcludedScopesAndForms(source: String) throws {
        let rule = try RestrictedLocalVariableNamesRule(configuration: ["restricted_names": ["foo", "_"]])
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksIndependentCallablesAndConditionalBranches() throws {
        let rule = try RestrictedLocalVariableNamesRule(configuration: ["restricted_names": ["foo"]])
        let source = """
        struct S {
            init() { let foo = 1 }
            var value: Int { let foo = 2; return foo }
        }
        #if FIRST
        let work = { var foo = 3 }
        #else
        func f() { let foo = 4 }
        #endif
        """
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [2, 3, 6, 8])
    }

    @Test
    func reportsUTF16ColumnWithCRLF() throws {
        let rule = try RestrictedLocalVariableNamesRule(configuration: ["restricted_names": ["foo"]])
        let source = "// header\r\nfunc f() { let emoji = \"😀\"; let foo = 1 }"
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 34)
    }

    @Test
    func validatesConfigurationAndSeverity() throws {
        let rule = try RestrictedLocalVariableNamesRule(configuration: [
            "restricted_names": ["foo"],
            "severity": "error",
        ])
        let file = SwiftLintFile(contents: "func f() { let foo = 1 }")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: RestrictedLocalVariableNamesRule.identifier)) {
            try RestrictedLocalVariableNamesRule(configuration: ["restricted_names": true])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func first() { let foo = 1 }
        // swiftlint:disable restricted_local_variable_names
        func ignored() { let foo = 2 }
        // swiftlint:enable restricted_local_variable_names
        func last() { let foo = 3 }
        """
        let config = try #require(makeConfig(["restricted_names": ["foo"]],
                                             RestrictedLocalVariableNamesRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
