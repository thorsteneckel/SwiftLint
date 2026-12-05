@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DocCReturnBeforeParameterRuleTests {
    @Test(arguments: [
        "/// - Returns: A value.\n/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }",
        "/// Summary.\n/// - Returns: A value.\n/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }",
        "struct Box {\n/// Summary.\n/// - Returns: A value.\n/// - Parameter _x1: A number.\n" +
            "private func f(_ x: Int) -> Int { x }\n}",
    ])
    func reportsAttachedFieldPair(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(DocCReturnBeforeParameterRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "/// - Parameter x: A number.\n/// - Returns: A value.\nfunc f(_ x: Int) -> Int { x }",
        "/// - Returns: A value.\nfunc f() -> Int { 1 }",
        "/// - Returns: \n/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }",
        "/// - Returns: A value.\n/// - Parameter x: \nfunc f(_ x: Int) -> Int { x }",
        "/// - Returns: A value.\n/// - Parameter x: A number.\n/// - Parameter y: A number.\n" +
            "func f(_ x: Int, _ y: Int) -> Int { x }",
        "/// - Returns: A value.\n/// More details.\n/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }",
        "/// - Returns: A value.\n///\n/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }",
        "/// - Returns: A value.\n\n/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }",
        "/// - Returns: A value.\n// Separate note.\n/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }",
        "/** Summary. */\n/// - Returns: A value.\n/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }",
        "/// Example.\n/// ```swift\n/// - Returns: A value.\n/// - Parameter x: A number.\n/// ```\n" +
            "func f(_ x: Int) -> Int { x }",
        "/// Example.\n///   - Returns: A value.\n///   - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }",
        "/// - Returns: `value`.\n/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }",
        "/// - Returns: A value.\n/// - Parameter x: café.\nfunc f(_ x: Int) -> Int { x }",
        "/// - Returns: A value.\n/// - Parameter x: A number.\n@MainActor func f(_ x: Int) -> Int { x }",
        "#if DEBUG\n/// - Returns: A value.\n/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }\n#endif",
        "func outer() {\n/// - Returns: A value.\n/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }\n}",
        "/// - Returns: A value.\n/// - Parameter x: A number.\nfunc f(",
    ])
    func skipsOtherOrAmbiguousForms(source: String) {
        #expect(DocCReturnBeforeParameterRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func triviaIsAttachedToEachFunctionSeparately() {
        let source = """
        /// - Returns: The first value.
        /// - Parameter x: A number.
        func first(_ x: Int) -> Int { x }
        // Separate note.
        /// - Returns: The second value.
        /// - Parameter y: A number.
        func second(_ y: Int) -> Int { y }
        """
        let result = DocCReturnBeforeParameterRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 6])
    }

    @Test
    func reportsPositionAfterUnicodeOnCRLFSource() {
        let source = "// 😀\r\n/// Summary.\r\n/// - Returns: A value.\r\n" +
            "/// - Parameter x: A number.\r\nfunc f(_ x: Int) -> Int { x }"
        let result = DocCReturnBeforeParameterRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 4)
        #expect(result.first?.location.character == 1)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try DocCReturnBeforeParameterRule(configuration: ["severity": "error"])
        let source = "/// - Returns: A value.\n/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }"
        #expect(rule.validate(file: SwiftLintFile(contents: source)).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: DocCReturnBeforeParameterRule.identifier)) {
            try DocCReturnBeforeParameterRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        /// Summary.
        /// - Returns: A value.
        /// - Parameter x: A number.
        func first(_ x: Int) -> Int { x }
        // swiftlint:disable docc_return_before_parameter
        /// Summary.
        /// - Returns: A value.
        /// - Parameter x: A number.
        func disabled(_ x: Int) -> Int { x }
        // swiftlint:enable docc_return_before_parameter
        /// Summary.
        /// - Returns: A value.
        /// - Parameter x: A number.
        func last(_ x: Int) -> Int { x }
        """
        let config = try #require(makeConfig(nil, DocCReturnBeforeParameterRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [3, 13])
    }
}
