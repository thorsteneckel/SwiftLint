@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UninitializedLocalVariableRuleTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func reportsSimpleLocalVariable(lineBreak: String) {
        let source = ["func f() {", "  var value: Int", "  value = 1", "}"].joined(separator: lineBreak)
        let result = UninitializedLocalVariableRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        if lineBreak != "\r" {
            #expect(result.first?.location.line == 2)
        }
    }

    @Test(arguments: [
        "var global: Int",
        "struct S { var property: Int }",
        "func f() { var value: Int = 1 }",
        "func f() { let value: Int; switch choice { case true: value = 1; case false: value = 2 } }",
        "func f() { var value: Int? }",
        "func f() { var value: Optional<Int> }",
        "func f() { var value: Int! }",
        "func f() { var value: [Int] }",
        "func f() { var value: Module.Type }",
        "func f() { var a, b: Int }",
        "func f() { var value: Int { 1 } }",
        "@MainActor func f() { var value: Int }",
        "func f() {\n#if DEBUG\nvar value: Int\n#endif\n}",
        "let value = #example({ var value: Int })",
        "func f() { var value: }",
    ])
    func skipsUnsupportedAndExcludedForms(source: String) {
        #expect(UninitializedLocalVariableRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksIndependentCallableBodies() {
        let source = """
        struct S {
            init() { var a: Int; a = 1 }
            var value: Int { var b: Int; b = 2; return b }
        }
        let work = { var c: Int; c = 3 }
        """
        let result = UninitializedLocalVariableRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [2, 3, 5])
    }

    @Test
    func doesNotResolveAnOptionalTypeAlias() {
        let source = "typealias Maybe = Int?\nfunc f() { var value: Maybe }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(UninitializedLocalVariableRule().validate(file: file).count == 1)
    }

    @Test
    func skipsAValidComputedLocalVariable() {
        let file = SwiftLintFile(contents: "func f() { var value: Int { 1 } }")
        #expect(!file.syntaxTree.hasError)
        #expect(UninitializedLocalVariableRule().validate(file: file).isEmpty)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try UninitializedLocalVariableRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "func f() { var value: Int; value = 1 }")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: UninitializedLocalVariableRule.identifier)) {
            try UninitializedLocalVariableRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func first() { var a: Int; a = 1 }
        // swiftlint:disable uninitialized_local_variable
        func ignored() { var b: Int; b = 2 }
        // swiftlint:enable uninitialized_local_variable
        func last() { var c: Int; c = 3 }
        """
        let config = try #require(makeConfig(nil, UninitializedLocalVariableRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
