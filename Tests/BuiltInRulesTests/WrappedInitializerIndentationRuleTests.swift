@testable import SwiftLintBuiltInRules
@testable import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct WrappedInitializerIndentationRuleTests {
    @Test(arguments: [
        "func f() {\n    let x =\n      value\n}",
        "func f() {\n    var x: Int =\n      1\n}",
        "func f() {\n    var x: Int? =\n      nil\n}",
        "func f() {\n    let x: Flag? =\n      candidate\n}",
        "func f() {\n    let x =\n          make()\n}",
        "func f() {\n    let x =\n      make(\n          value\n      )\n}",
        "func f() {\n    let café =\n      value\n}",
        "func f() { let action = {\n    let x =\n      value\n} }",
        "func f() { switch kind { default:\n    let x =\n      value\n} }",
    ])
    func reportsSimpleLocalInitializers(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(WrappedInitializerIndentationRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "func f() {\n    let x = value\n}",
        "func f() {\n    let x =\n        value\n}",
        "let x =\n  value",
        "struct S {\n    let x =\n      value\n}",
        "func f() {\n    let a = 1, b =\n      value\n}",
        "func f() {\n    let (a, b) =\n      value\n}",
        "func f() {\n    let x =\n      1 + 2\n}",
        "func f() {\n    let x =\n      try make()\n}",
        "func f() {\n    let x =\n      [1, 2]\n}",
        "func f() {\n    let x: Int?? =\n      nil\n}",
        "func f() {\n    let x: Swift.Int? =\n      nil\n}",
        "func f() {\n    let x: [Int]? =\n      nil\n}",
        "func f() {\n    let x: Int! =\n      nil\n}",
        "func f() {\n    let x: Int? =\n        nil\n}",
        "func f() {\n    let x =\n      #example()\n}",
        "func f() {\n    @Wrapper var x =\n      value\n}",
        "func f() {\n    let x =\n      // explanation\n      value\n}",
        "func f() {\n    let x =\n\tvalue\n}",
        "#if DEBUG\nfunc f() {\n    let x =\n      value\n}\n#endif",
        "func f() {\n    let x =",
    ])
    func skipsOutsideTheSelectedScope(source: String) {
        #expect(WrappedInitializerIndentationRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func skipsMultilineStringWithoutChangingItsContents() {
        let source = #"""
        func f() {
            let value =
              """
                meaningful indentation
              """
        }
        """#
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(WrappedInitializerIndentationRule().validate(file: file).isEmpty)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func handlesPhysicalLineEndings(lineBreak: String) {
        let source = ["func f() {", "    let x =", "      value", "}"].joined(separator: lineBreak)
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(WrappedInitializerIndentationRule().validate(file: file).count == 1)
    }

    @Test
    func checksPositionAndConfiguredWidth() throws {
        let source = "func f() {\n    let x =\n      value\n}"
        let file = SwiftLintFile(contents: source)
        let result = WrappedInitializerIndentationRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
        #expect(result.first?.location.character == 7)
        let width = try WrappedInitializerIndentationRule(configuration: ["indentation_width": 2])
        #expect(width.validate(file: file).isEmpty)
        let extreme = try WrappedInitializerIndentationRule(configuration: ["indentation_width": Int.max])
        #expect(extreme.validate(file: file).count == 1)
    }

    @Test
    func validNextDirectiveIsNotSuperfluous() throws {
        let source = """
        func f() {
            let value =
                // swiftlint:disable:next wrapped_initializer_indentation
              make()
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(WrappedInitializerIndentationRule().validate(file: file).count == 1)
        let config = try #require(makeConfig(nil, WrappedInitializerIndentationRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func validThisDirectiveSuppressesFinding() throws {
        let source = """
        func f() {
            let value =
              make() // swiftlint:disable:this wrapped_initializer_indentation
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(WrappedInitializerIndentationRule().validate(file: file).count == 1)
        let config = try #require(makeConfig(nil, WrappedInitializerIndentationRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func intentionalCommentStillMakesDisableSuperfluous() throws {
        let source = """
        func f() {
            let value =
                // explanation
                // swiftlint:disable:next wrapped_initializer_indentation
              make()
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(WrappedInitializerIndentationRule().validate(file: file).isEmpty)
        let config = try #require(makeConfig(nil, WrappedInitializerIndentationRule.identifier))
        #expect(violations(Example(code: source), config: config).map(\.ruleIdentifier) ==
                ["superfluous_disable_command"])
    }

    @Test(arguments: [
        "func f() {\n    let x =\n      // ordinary\n      value\n}",
        "func f() {\n    let x =\n      // swiftlint:disable:unknown wrapped_initializer_indentation\n      value\n}",
        "func f() {\n    let x =\n      /* swiftlint:disable:next wrapped_initializer_indentation */\n      value\n}",
    ])
    func ordinaryAndInvalidCommentsStayExemptInLinter(source: String) throws {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(WrappedInitializerIndentationRule().validate(file: file).isEmpty)
        let config = try #require(makeConfig(nil, WrappedInitializerIndentationRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func configuresSeverityAndInvalidWidth() async throws {
        let file = SwiftLintFile(contents: "func f() {\n    let x =\n      value\n}")
        let rule = try WrappedInitializerIndentationRule(configuration: ["severity": "error"])
        #expect(rule.validate(file: file).first?.severity == .error)
        let output = try await Issue.captureConsole {
            var config = WrappedInitializerIndentationConfiguration()
            try config.apply(configuration: ["indentation_width": 0])
            #expect(config.indentationWidth == 4)
        }
        #expect(output == "warning: Invalid configuration for 'wrapped_initializer_indentation' rule. " +
                "Falling back to default.")
    }
}
