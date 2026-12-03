@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct BlankLineBetweenGlobalFunctionsRuleTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func reportsAdjacentGlobalFunctions(lineBreak: String) {
        let source = ["let sentinel = 0", "func first() {}", "func second() {}"].joined(separator: lineBreak)
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = BlankLineBetweenGlobalFunctionsRule().validate(file: file)
        #expect(result.count == 1)
        if lineBreak != "\r" {
            #expect(result.first?.location.line == 3)
        }
        #expect(result.first?.location.character == 1)
    }

    @Test(arguments: [
        "func first() {}\n\nfunc second() {}",
        "func first() {}; func second() {}",
        "func outer() { func first() {}\nfunc second() {} }",
        "struct S { func first() {}\nfunc second() {} }",
        "func first() {}\nlet value = 0\nfunc second() {}",
        "func first() {}\n// Explanation.\nfunc second() {}",
        "func first() {} // Trailing explanation.\nfunc second() {}",
        "func first() { /* Explanation. */ }\nfunc second() {}",
        "func first() {}\n@available(*, deprecated) func second() {}",
        "func first() {}\n#if DEBUG\nfunc second() {}\n#endif",
        "#if DEBUG\nfunc first() {}\nfunc second() {}\n#endif",
        "func first() { #example() }\nfunc second() {}",
        "func first() {\n#if DEBUG\nwork()\n#endif\n}\nfunc second() {}",
    ])
    func skipsOtherOrAmbiguousForms(source: String) {
        #expect(BlankLineBetweenGlobalFunctionsRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsEachAdjacentPair() {
        let source = "func first() {}\nfunc second() {}\nfunc third() {}"
        let result = BlankLineBetweenGlobalFunctionsRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 3])
    }

    @Test
    func unrelatedConditionalBlockDoesNotSuppressAnEligiblePair() {
        let source = "#if DEBUG\nlet extra = 1\n#endif\nfunc first() {}\nfunc second() {}"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = BlankLineBetweenGlobalFunctionsRule().validate(file: file)
        #expect(result.map(\.location.line) == [5])
    }

    @Test
    func skipsMalformedFunction() {
        let file = SwiftLintFile(contents: "func first() { let x = }\nfunc second() {}")
        #expect(file.syntaxTree.hasError)
        #expect(BlankLineBetweenGlobalFunctionsRule().validate(file: file).isEmpty)
    }

    @Test
    func reportsPositionAfterUnicodeAndCRLF() {
        let source = "let emoji = \"😀\"\r\nfunc first() {}\r\nfunc second() {}"
        let result = BlankLineBetweenGlobalFunctionsRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
        #expect(result.first?.location.character == 1)
    }

    @Test
    func severityAndInvalidConfiguration() throws {
        let rule = try BlankLineBetweenGlobalFunctionsRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "func first() {}\nfunc second() {}")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: BlankLineBetweenGlobalFunctionsRule.identifier)) {
            try BlankLineBetweenGlobalFunctionsRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        let disable = 0 // swiftlint:disable blank_line_between_global_functions
        func ignoredFirst() {}
        func ignoredSecond() {}
        let enable = 0 // swiftlint:enable blank_line_between_global_functions
        func first() {}
        func second() {}
        """
        let direct = BlankLineBetweenGlobalFunctionsRule().validate(file: SwiftLintFile(contents: source))
        #expect(direct.count == 2)
        let config = try #require(makeConfig(nil, BlankLineBetweenGlobalFunctionsRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.map(\.location.line) == [6])
    }
}
