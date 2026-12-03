@testable import SwiftLintBuiltInRules
@testable import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FirstMultilineElementIndentationTests {
    @Test(arguments: [
        "func f(\n  a: Int\n) {}",
        "struct S {\n    init(\n      a: Int\n    ) {}\n}",
        "foo(\n  value\n)",
        "foo(\n      value\n)",
        "let x = foo(\n    bar(\n      value\n    )\n)",
        "func grüßen(\n  name: String\n) {}",
    ])
    func reportsIncorrectFirstIndentation(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(FirstMultilineElementIndentationRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "func f() {}",
        "func f(a: Int,\n       b: Int) {}",
        "func f(\n    a: Int,\n    b: Int\n) {}",
        "foo(\n    a,\n    b\n)",
        "let x = foo(\n    bar(\n        value\n    )\n)",
        "foo(\n  // explanation\n  value\n)",
        "foo(\n  // swiftlint:disable:unknown first_multiline_element_indentation\n  value\n)",
        "foo(\n\tvalue\n)",
        "#if DEBUG\nfoo(\n  value\n)\n#endif",
        "#example(foo(\n  value\n))",
        "foo(\n  value",
    ])
    func skipsAllowedOrUncertainForms(source: String) {
        #expect(FirstMultilineElementIndentationRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func handlesPhysicalLineEndings(lineBreak: String) {
        let source = ["foo(", "  value", ")"].joined(separator: lineBreak)
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(FirstMultilineElementIndentationRule().validate(file: file).count == 1)
    }

    @Test
    func reportsPositionAfterUnicodeWithCRLF() {
        let source = "let emoji = \"😀\"\r\nfoo(\r\n  value\r\n)"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = FirstMultilineElementIndentationRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
        #expect(result.first?.location.character == 3)
    }

    @Test
    func configuresWidthAndScopes() throws {
        let parameter = SwiftLintFile(contents: "func f(\n  a: Int\n) {}")
        let argument = SwiftLintFile(contents: "foo(\n  value\n)")
        let width = try FirstMultilineElementIndentationRule(configuration: ["indentation_width": 2])
        #expect(width.validate(file: parameter).isEmpty)
        #expect(width.validate(file: argument).isEmpty)
        let noParameters = try FirstMultilineElementIndentationRule(configuration: ["check_parameters": false])
        let noArguments = try FirstMultilineElementIndentationRule(configuration: ["check_arguments": false])
        #expect(noParameters.validate(file: parameter).isEmpty)
        #expect(noParameters.validate(file: argument).count == 1)
        #expect(noArguments.validate(file: argument).isEmpty)
        #expect(noArguments.validate(file: parameter).count == 1)
    }

    @Test
    func extremeWidthDoesNotOverflow() throws {
        let source = "    foo(\n      value\n    )"
        let rule = try FirstMultilineElementIndentationRule(configuration: ["indentation_width": Int.max])
        #expect(rule.validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test
    func laterAlignmentIsLeftToExistingRules() {
        let parameter = SwiftLintFile(contents: "func f(\n  a: Int,\n  b: Int\n) {}")
        let argument = SwiftLintFile(contents: "foo(\n  a,\n  b\n)")
        let rule = FirstMultilineElementIndentationRule()
        #expect(rule.validate(file: parameter).count == 1)
        #expect(rule.validate(file: argument).count == 1)
        #expect(VerticalParameterAlignmentRule().validate(file: parameter).isEmpty)
        #expect(VerticalParameterAlignmentOnCallRule().validate(file: argument).isEmpty)
    }

    @Test
    func validNextDirectiveIsNotSuperfluous() throws {
        let source = """
        foo(
            // swiftlint:disable:next first_multiline_element_indentation
          value
        )
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(FirstMultilineElementIndentationRule().validate(file: file).count == 1)
        let config = try #require(makeConfig(nil, FirstMultilineElementIndentationRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test(arguments: [
        "foo(\n  // ordinary explanation\n  value\n)",
        "foo(\n  // swiftlint:disable:unknown first_multiline_element_indentation\n  value\n)",
        "foo(\n  /* swiftlint:disable:next first_multiline_element_indentation */\n  value\n)",
    ])
    func ordinaryAndInvalidGapCommentsStayExemptInLinter(source: String) throws {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(FirstMultilineElementIndentationRule().validate(file: file).isEmpty)
        let config = try #require(makeConfig(nil, FirstMultilineElementIndentationRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func validThisDirectiveSuppressesFinding() throws {
        let source = """
        foo(
          value // swiftlint:disable:this first_multiline_element_indentation
        )
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(FirstMultilineElementIndentationRule().validate(file: file).count == 1)
        let config = try #require(makeConfig(nil, FirstMultilineElementIndentationRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func ordinaryCommentStillMakesDisableSuperfluous() throws {
        let source = """
        foo(
            // explanation
            // swiftlint:disable:next first_multiline_element_indentation
          value
        )
        """
        let file = SwiftLintFile(contents: source)
        #expect(FirstMultilineElementIndentationRule().validate(file: file).isEmpty)
        let config = try #require(makeConfig(nil, FirstMultilineElementIndentationRule.identifier))
        let result = violations(Example(code: source), config: config)
        #expect(result.map(\.ruleIdentifier) == ["superfluous_disable_command"])
    }

    @Test
    func configuresSeverity() throws {
        let file = SwiftLintFile(contents: "foo(\n  value\n)")
        let rule = try FirstMultilineElementIndentationRule(configuration: ["severity": "error"])
        #expect(rule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidWidthRestoresDefault() async throws {
        let output = try await Issue.captureConsole {
            var config = FirstElementIndentationConfiguration<FirstMultilineElementIndentationRule>()
            try config.apply(configuration: ["indentation_width": 0])
            #expect(config.indentationWidth == 4)
        }
        #expect(output == "warning: Invalid configuration for 'first_multiline_element_indentation' rule. " +
                "Falling back to default.")
    }
}
