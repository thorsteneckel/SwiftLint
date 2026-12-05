@testable import SwiftLintBuiltInRules
@testable import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)  // swiftlint:disable:next type_name
struct SimpleBinaryContinuationIndentationRuleTests {
    @Test(arguments: ["+", "-", "*", "/"])
    func reportsSimpleWrittenOperators(operation: String) {
        let source = "let x = a \(operation)\n  b"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SimpleBinaryContinuationIndentationRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "let x = foo(a +\n  b)",
        "let x = [a +\n  b]",
        "let x = array[a +\n  b]",
        "let\tx = a +\n  b",
    ])
    func checksSimpleSequencesInSupportedEnclosingContexts(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SimpleBinaryContinuationIndentationRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "let x = a + b",
        "let x = a +\n    b",
        "let x = a +\n  b + c",
        "let x = a +\n  -b",
        "let x = (a +\n  b)",
        "let x = a <+>\n  b",
        "let x = a\n  + b",
        "let x = foo(_:) +\n  b",
        "let x = a +\n  foo(_:)",
        "let x = a +\n  // explanation\n  b",
        "let x = a +\n\tb",
        "#if DEBUG\nlet x = a +\n  b\n#endif",
        "let x = #example(a +\n  b)",
        "let x = a +",
    ])
    func skipsOutsideTheSelectedScope(source: String) {
        #expect(SimpleBinaryContinuationIndentationRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func handlesPhysicalLineEndings(lineBreak: String) {
        let source = ["let x = a +", "  b"].joined(separator: lineBreak)
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = SimpleBinaryContinuationIndentationRule().validate(file: file)
        #expect(result.count == 1)
        if lineBreak != "\r" {
            #expect(result.first?.location.line == 2)
            #expect(result.first?.location.character == 3)
        }
    }

    @Test
    func checksConfiguredWidthPositionAndOverflow() throws {
        let source = "let café = a +\n  b"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = SimpleBinaryContinuationIndentationRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 3)
        let width = try SimpleBinaryContinuationIndentationRule(configuration: ["indentation_width": 2])
        #expect(width.validate(file: file).isEmpty)
        let extreme = try SimpleBinaryContinuationIndentationRule(configuration: ["indentation_width": Int.max])
        #expect(extreme.validate(file: file).count == 1)
        let indented = SwiftLintFile(contents: "func f() {\n    let x = a +\n      b\n}")
        #expect(extreme.validate(file: indented).count == 1)
    }

    @Test
    func validNextDirectiveIsNotSuperfluous() throws {
        let source = """
        let x = a +
            // swiftlint:disable:next simple_binary_continuation_indentation
          b
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SimpleBinaryContinuationIndentationRule().validate(file: file).count == 1)
        let config = try #require(makeConfig(nil, SimpleBinaryContinuationIndentationRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func validThisDirectiveSuppressesFinding() throws {
        let source = """
        let x = a +
          b // swiftlint:disable:this simple_binary_continuation_indentation
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SimpleBinaryContinuationIndentationRule().validate(file: file).count == 1)
        let config = try #require(makeConfig(nil, SimpleBinaryContinuationIndentationRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func intentionalCommentStillMakesDisableSuperfluous() throws {
        let source = """
        let x = a +
            // explanation
            // swiftlint:disable:next simple_binary_continuation_indentation
          b
        """
        let file = SwiftLintFile(contents: source)
        #expect(SimpleBinaryContinuationIndentationRule().validate(file: file).isEmpty)
        let config = try #require(makeConfig(nil, SimpleBinaryContinuationIndentationRule.identifier))
        #expect(violations(Example(code: source), config: config).map(\.ruleIdentifier) ==
                ["superfluous_disable_command"])
    }

    @Test(arguments: [
        "let x = a +\n  // ordinary\n  b",
        "let x = a +\n  // swiftlint:disable:unknown simple_binary_continuation_indentation\n  b",
        "let x = a +\n  /* swiftlint:disable:next simple_binary_continuation_indentation */\n  b",
    ])
    func ordinaryAndInvalidCommentsStayExemptInLinter(source: String) throws {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SimpleBinaryContinuationIndentationRule().validate(file: file).isEmpty)
        let config = try #require(makeConfig(nil, SimpleBinaryContinuationIndentationRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func configuresSeverityAndInvalidWidth() async throws {
        let file = SwiftLintFile(contents: "let x = a +\n  b")
        let rule = try SimpleBinaryContinuationIndentationRule(configuration: ["severity": "error"])
        #expect(rule.validate(file: file).first?.severity == .error)
        let output = try await Issue.captureConsole {
            var config = SimpleBinaryContinuationIndentationConfiguration()
            try config.apply(configuration: ["indentation_width": 0])
            #expect(config.indentationWidth == 4)
        }
        #expect(output == "warning: Invalid configuration for 'simple_binary_continuation_indentation' rule. " +
                "Falling back to default.")
    }
}
