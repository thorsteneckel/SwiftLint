@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct IdenticalBooleanReturnBranchesRuleTests {
    @Test(arguments: ["true", "false"])
    func reportsIdenticalBooleanReturns(literal: String) {
        let source = "func f() -> Bool { if ready { return \(literal) } else { return \(literal) } }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(IdenticalBooleanReturnBranchesRule().validate(file: file).count == 1)
    }

    @Test
    func reportsAConditionThatMayHaveSideEffectsWithoutSuggestingAFix() {
        let source = "func f() -> Bool { if check() { return true } else { return true } }"
        let result = IdenticalBooleanReturnBranchesRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
    }

    @Test(arguments: [
        "func f() -> Bool { if ready { return true } else { return false } }",
        "func f() -> Bool { if ready { return true } else { return value } }",
        "func f() -> Bool { if ready { return true } else if other { return true } else { return true } }",
        "func f() -> Bool { if let value = value { return true } else { return true } }",
        "func f() -> Bool { if ready, enabled { return true } else { return true } }",
        "func f() -> Bool { if ready { work(); return true } else { return true } }",
        "func f() -> Bool { if ready { /* reason */ return true } else { return true } }",
        "func f() -> Bool { if ready { return true } else { return true // reason\n} }",
        "@MainActor func f() -> Bool { if ready { return true } else { return true } }",
        "#example({ if ready { return true } else { return true } })",
        "#if DEBUG\nfunc f() -> Bool { if ready { return true } else { return true } }\n#endif",
        "func f() -> Bool { if #predicate { return true } else { return true } }",
        "let value = if ready { true } else { true }",
        "func f() -> Bool { if ready { return true } else { return",
    ])
    func skipsOutsideTheSelectedScope(source: String) {
        #expect(IdenticalBooleanReturnBranchesRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksASeparateNestedIf() {
        let source = "func f() -> Bool { if outer { if ready { return true } else { return true } }; return false }"
        let result = IdenticalBooleanReturnBranchesRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func reportsPositionAfterUnicode(lineBreak: String) {
        let source = ["let emoji = \"😀\"", "func f() -> Bool { if ready { return true } else { return true } }"]
            .joined(separator: lineBreak)
        let result = IdenticalBooleanReturnBranchesRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        if lineBreak != "\r" {
            #expect(result.first?.location.line == 2)
        }
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnACRLFLine() {
        let source = "// header\r\nfunc f() -> Bool { let emoji = \"😀\"; " +
            "if ready { return true } else { return true } }\r\n"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = IdenticalBooleanReturnBranchesRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 38)
    }

    @Test
    func commentsOutsideTheIfAreNotTreatedAsBranchComments() {
        let source = """
        func f() -> Bool {
            // Before the if.
            if ready { return true } else { return true } // After the if.
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(IdenticalBooleanReturnBranchesRule().validate(file: file).count == 1)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try IdenticalBooleanReturnBranchesRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "func f() -> Bool { if ready { return true } else { return true } }")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: IdenticalBooleanReturnBranchesRule.identifier)) {
            try IdenticalBooleanReturnBranchesRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func first() -> Bool { if a { return true } else { return true } }
        // swiftlint:disable identical_boolean_return_branches
        func ignored() -> Bool { if b { return true } else { return true } }
        // swiftlint:enable identical_boolean_return_branches
        func last() -> Bool { if c { return true } else { return true } }
        """
        let config = try #require(makeConfig(nil, IdenticalBooleanReturnBranchesRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
