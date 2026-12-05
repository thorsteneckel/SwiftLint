@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct OppositeBooleanReturnBranchesRuleTests {
    @Test(arguments: [("true", "false"), ("false", "true")])
    func reportsOppositeBooleanReturns(first: String, second: String) {
        let source = "func f() -> Bool { if ready { return \(first) } else { return \(second) } }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(OppositeBooleanReturnBranchesRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "@MainActor func f() -> Bool { if ready { return true } else { return false } }",
        "@MainActor struct S { func f() -> Bool { if ready { return true } else { return false } } }",
        "let f = { @Sendable () -> Bool in if ready { return true } else { return false } }",
    ])
    func checksAttributedScopes(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(OppositeBooleanReturnBranchesRule().validate(file: file).count == 1)
    }

    @Test
    func reportsASideEffectingConditionWithoutSuggestingAFix() {
        let source = "func f() -> Bool { if check() { return true } else { return false } }"
        let result = OppositeBooleanReturnBranchesRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
    }

    @Test(arguments: [
        "func f() -> Bool { if ready { return true } else { return true } }",
        "func f() -> Bool { if ready { return false } else { return false } }",
        "func f() -> Bool { if ready { return true } else { return other } }",
        "func f() -> Bool { if ready { return true } else if other { return false } else { return true } }",
        "func f() -> Bool { if let value = value { return true } else { return false } }",
        "func f() -> Bool { if ready, enabled { return true } else { return false } }",
        "func f() -> Bool { if ready { work(); return true } else { return false } }",
        "func f() -> Bool { if ready { /* reason */ return true } else { return false } }",
        "func f() -> Bool { if ready { return true } else { return false // reason\n} }",
        "#example({ if ready { return true } else { return false } })",
        "@Feature({ if ready { return true } else { return false } }) func f() {}",
        "#if DEBUG\nfunc f() -> Bool { if ready { return true } else { return false } }\n#endif",
        "func f() -> Bool { if #predicate { return true } else { return false } }",
        "let value = if ready { true } else { false }",
        "func f() -> Bool { if ready { return true } else { return",
    ])
    func skipsOutsideTheSelectedScope(source: String) {
        #expect(OppositeBooleanReturnBranchesRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksASeparateNestedIf() {
        let source = "func f() -> Bool { if outer { if ready { return true } else { return false } }; return false }"
        let result = OppositeBooleanReturnBranchesRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnACRLFLine() {
        let source = "// header\r\nfunc f() -> Bool { let emoji = \"😀\"; " +
            "if ready { return true } else { return false } }\r\n"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = OppositeBooleanReturnBranchesRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 38)
    }

    @Test
    func commentsOutsideTheIfAreNotTreatedAsBranchComments() {
        let source = """
        func f() -> Bool {
            // Before the if.
            if ready { return true } else { return false } // After the if.
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(OppositeBooleanReturnBranchesRule().validate(file: file).count == 1)
    }

    @Test
    func honorsNextLineDisableInAttributedScope() throws {
        let source = """
        @MainActor func f() -> Bool {
            // swiftlint:disable:next opposite_boolean_return_branches
            if ready { return true } else { return false }
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(OppositeBooleanReturnBranchesRule().validate(file: file).count == 1)
        let config = try #require(makeConfig(nil, OppositeBooleanReturnBranchesRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try OppositeBooleanReturnBranchesRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "func f() -> Bool { if ready { return true } else { return false } }")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: OppositeBooleanReturnBranchesRule.identifier)) {
            try OppositeBooleanReturnBranchesRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func first() -> Bool { if a { return true } else { return false } }
        // swiftlint:disable opposite_boolean_return_branches
        @MainActor func ignored() -> Bool { if b { return true } else { return false } }
        // swiftlint:enable opposite_boolean_return_branches
        func last() -> Bool { if c { return true } else { return false } }
        """
        let config = try #require(makeConfig(nil, OppositeBooleanReturnBranchesRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
