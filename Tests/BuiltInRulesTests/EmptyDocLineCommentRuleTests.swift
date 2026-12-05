@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct EmptyDocLineCommentRuleTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func reportsOneFindingForAnEmptyGroup(lineBreak: String) {
        let source = ["///", "///  ", "func work() {}"].joined(separator: lineBreak)
        let result = EmptyDocLineCommentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 1)
    }

    @Test(arguments: [
        "/// Description\nfunc work() {}",
        "///\n/// Description\nfunc work() {}",
        "/// Description\n///\n/// Details\nfunc work() {}",
        "/** */\nfunc work() {}",
        "////\nfunc work() {}",
        "///\n\nfunc work() {}",
        "///\n// explanation\nfunc work() {}",
        "///\n#if DEBUG\nfunc work() {}\n#endif",
        "#if DEBUG\n///\nfunc work() {}\n#endif",
        "///\n@freestanding(expression)\nmacro value() -> Int = #externalMacro(module: \"M\", type: \"T\")",
        "///",
        "let text = \"///\"",
    ])
    func skipsContentAndUnsupportedContexts(source: String) {
        #expect(EmptyDocLineCommentRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func handlesWhitespaceAndAttributes() {
        let source = "/// \u{00A0}\n@available(*, deprecated)\nfunc work() {}"
        #expect(EmptyDocLineCommentRule().validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test
    func skipsActualMacroDeclarations() {
        let source = "///\n@freestanding(expression)\nmacro value() -> Int = #externalMacro(module: \"M\", type: \"T\")"
        let file = SwiftLintFile(contents: source)
        let declaration = file.syntaxTree.statements.first?.item.as(MacroDeclSyntax.self)
        #expect(declaration != nil)
        #expect(declaration?.hasError == false)
        #expect(EmptyDocLineCommentRule().validate(file: file).isEmpty)
    }

    @Test
    func reportsSeparateDeclarationsIndependently() {
        let source = "///\nstruct First {}\n///\nfunc second() {}"
        let result = EmptyDocLineCommentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [1, 3])
    }

    @Test
    func reportsAnEmptyGroupAfterASeparatedNonemptyGroup() {
        let source = "/// Description\n\n///\nfunc work() {}"
        let result = EmptyDocLineCommentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func skipsAdjacentMixedDocumentationGroups(newline: String) {
        for lines in [
            ["/** Description. */", "///", "func work() {}"],
            ["///", "/** Description. */", "func work() {}"],
            ["/** Description. */ ///", "func work() {}"],
            ["/** Description. */", "///", "///", "func work() {}"],
        ] {
            let file = SwiftLintFile(contents: lines.joined(separator: newline))
            #expect(EmptyDocLineCommentRule().validate(file: file).isEmpty)
        }
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func checksASeparateLineGroupAfterADocBlock(newline: String) {
        let source = ["/** Description. */", "", "///", "func work() {}"].joined(separator: newline)
        let result = EmptyDocLineCommentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        if newline != "\r" {
            #expect(result.first?.location.line == 3)
        }
    }

    @Test
    func canOverlapLocalDocumentationRule() {
        let source = "func work() {\n    ///\n    let value = 1\n    print(value)\n}"
        let file = SwiftLintFile(contents: source)
        #expect(EmptyDocLineCommentRule().validate(file: file).count == 1)
        #expect(LocalDocCommentRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "let result = #example({\n    ///\n    let value = 1\n    return value\n})",
        "@Example({\n    ///\n    let value = 1\n    return value\n}) struct Container {}",
    ])
    func checksDeclarationsInsideMacroAndAttributeArguments(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(EmptyDocLineCommentRule().validate(file: file).count == 1)
    }

    @Test
    func skipsMalformedDeclaration() {
        let file = SwiftLintFile(contents: "///\nfunc broken() { let value =\n}")
        #expect(file.syntaxTree.hasError)
        #expect(EmptyDocLineCommentRule().validate(file: file).isEmpty)
    }

    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "///\nfunc work() {}")
        let rule = try EmptyDocLineCommentRule(configuration: ["severity": "error"])
        #expect(EmptyDocLineCommentRule().validate(file: file).first?.severity == .warning)
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: EmptyDocLineCommentRule.identifier)) {
            try EmptyDocLineCommentRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        ///
        func first() {}
        // swiftlint:disable empty_doc_line_comment
        ///
        func second() {}
        // swiftlint:enable empty_doc_line_comment
        ///
        func third() {}
        """
        let config = try #require(makeConfig(nil, EmptyDocLineCommentRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 7])
    }
}
