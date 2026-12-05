@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ConditionalLiteralReturnRuleTests {
    @Test(arguments: [
        "func f() -> Int { if ready { return 1 } else { return 2 } }",
        "func f() -> Int { if check() { return 0x10 } else { return 2_000 } }",
        "func f() -> Double { if ready { return 1.0 } else { return 2.5 } }",
        "func f() -> Double { if ready { return 1 } else { return 2.5 } }",
        "func f() -> Int { if ready { return 1 } else { return 1 } }",
        "func f() -> String { if ready { return \"yes\" } else { return \"no\" } }",
        "func f() -> String { if ready { return \"\" } else { return \"\" } }",
        "let action = { if ready { return 1 } else { return 2 } }",
        "struct S { var value: Int { if ready { return 1 } else { return 2 } } }",
    ])
    func reportsSelectedForms(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(ConditionalLiteralReturnRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "func f() -> Bool { if ready { return true } else { return false } }",
        "func f() -> Bool { if ready { return true } else { return true } }",
        "func f() -> Int? { if ready { return nil } else { return 2 } }",
        "func f() -> Int { if ready { return -1 } else { return 2 } }",
        "func f() -> Int { if ready { return other } else { return 2 } }",
        "func f() -> Int { if let x = x { return 1 } else { return 2 } }",
        "func f() -> Int { if a, b { return 1 } else { return 2 } }",
        "func f() -> Int { if ready { work(); return 1 } else { return 2 } }",
        "func f() -> Int { if ready { return 1 } else if other { return 2 } else { return 3 } }",
        "func f() -> Int { if ready { return 1 } }",
        "func f() -> Int { if ready { /* note */ return 1 } else { return 2 } }",
        "func f() -> String { if ready { return \"\\(value)\" } else { return \"no\" } }",
        #"func f() -> String { if ready { return "a\n" } else { return "no" } }"#,
        ##"func f() -> String { if ready { return "\"" } else { return "no" } }"##,
        ##"func f() -> String { if ready { return #"yes"# } else { return "no" } }"##,
        "@MainActor func f() -> Int { if ready { return 1 } else { return 2 } }",
        "let action = { @MainActor in if ready { return 1 } else { return 2 } }",
        "func f() -> Int { #example({ if ready { return 1 } else { return 2 } }) }",
        "func f() -> Int {\n#if DEBUG\nif ready { return 1 } else { return 2 }\n#endif\n}",
        "let value = if ready { 1 } else { 2 }",
        "func f() -> Int { if ready { return 1 } else { return",
    ])
    func ignoresOtherOrAmbiguousForms(source: String) {
        #expect(ConditionalLiteralReturnRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func neighboringCommentsDoNotSuppressReport() {
        let source = "func f() -> Int {\n// rationale\nif ready { return 1 } else { return 2 } // done\n}"
        let result = ConditionalLiteralReturnRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
    }

    @Test
    func reportsUTF16ColumnOnCRLFLine() {
        let source = "// header\r\nfunc f() -> Int { let emoji = \"😀\"; if ready { return 1 } else { return 2 } }\r\n"
        let result = ConditionalLiteralReturnRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 37)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try ConditionalLiteralReturnRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "func f() -> Int { if ready { return 1 } else { return 2 } }")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: ConditionalLiteralReturnRule.identifier)) {
            try ConditionalLiteralReturnRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func first() -> Int { if a { return 1 } else { return 2 } }
        // swiftlint:disable conditional_literal_return
        func disabled() -> Int { if b { return 1 } else { return 2 } }
        // swiftlint:enable conditional_literal_return
        func last() -> Int { if c { return 1 } else { return 2 } }
        """
        let config = try #require(makeConfig(nil, ConditionalLiteralReturnRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
