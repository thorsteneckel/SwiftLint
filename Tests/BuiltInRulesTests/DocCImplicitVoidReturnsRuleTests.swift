@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DocCImplicitVoidReturnsRuleTests {
    @Test(arguments: [
        "/// - Returns: Nothing.\npublic func f() {}",
        "/// Summary.\n/// - Returns: Completion.\npublic func f(_ value: Int) {}",
        "struct Box {\n/// - Returns: Nothing.\npublic func f() {}\n}",
    ])
    func reportsSimpleAttachedReturnField(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(DocCImplicitVoidReturnsRule().validate(file: file).count == 1)
    }

    @Test
    func reportsInsideNonlocalNestedTypes() {
        let source = """
        struct Outer {
            struct Inner {
                /// - Returns: Completion.
                public func f() {}
            }
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(DocCImplicitVoidReturnsRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "if ready {\n/// - Returns: Nothing.\npublic func f() {}\n}",
        "do {\n/// - Returns: Nothing.\npublic func f() {}\n}",
        "switch value {\ncase 0:\n/// - Returns: Nothing.\npublic func f() {}\ndefault: break\n}",
        "do {\nstruct Local {\n/// - Returns: Nothing.\npublic func f() {}\n}\n}",
    ])
    func skipsLocalsInTopLevelControlFlow(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(DocCImplicitVoidReturnsRule().validate(file: file).isEmpty)
    }

    @Test(arguments: [
        "/// - Returns: Nothing.\npublic func f() -> Void {}",
        "/// - Returns: Nothing.\npublic func f() -> () {}",
        "/// - Returns: Nothing.\npublic func f() -> Never { fatalError() }",
        "/// - Returns: A value.\npublic func f() -> Int { 1 }",
        "/// - Returns: Nothing.\nfunc f() {}",
        "/// - Returns: Nothing.\nprivate func f() {}",
        "/// - Returns: Nothing.\npublic static func f() {}",
        "/// - Returns: Nothing.\n@MainActor public func f() {}",
        "/// - Returns: Nothing.\npublic func f() async {}",
        "/// - Returns: Nothing.\npublic func f<T>(_ value: T) {}",
        "/// - Returns: Nothing.\npublic func f()",
        "/// - Returns: Nothing.\npublic init() {}",
        "/// - Returns: Nothing.\n\npublic func f() {}",
        "/// - Returns: Nothing.\n// Separate note.\npublic func f() {}",
        "/// - Returns: \npublic func f() {}",
        "/// - Returns: `nothing`.\npublic func f() {}",
        "/// - Returns: café.\npublic func f() {}",
        "/// 1. Summary.\n/// - Returns: Nothing.\npublic func f() {}",
        "/// Summary.\n///\n/// - Returns: Nothing.\npublic func f() {}",
        "/// Example.\n/// ```swift\n/// - Returns: Nothing.\n/// ```\npublic func f() {}",
        "/** - Returns: Nothing. */\npublic func f() {}",
        "#if DEBUG\n/// - Returns: Nothing.\npublic func f() {}\n#endif",
        "func outer() {\n/// - Returns: Nothing.\npublic func f() {}\n}",
        "let text = \"/// - Returns: Nothing.\"\npublic func f() {}",
    ])
    func skipsOtherOrAmbiguousForms(source: String) {
        #expect(DocCImplicitVoidReturnsRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func triviaIsAttachedToEachFunctionSeparately() {
        let source = """
        /// - Returns: First completion.
        public func first() {}
        // Separate note.
        /// - Returns: Second completion.
        public func second() {}
        """
        let result = DocCImplicitVoidReturnsRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 4])
    }

    @Test
    func reportsPositionAfterUnicodeOnCRLFSource() {
        let source = "// 😀\r\n/// Summary.\r\n/// - Returns: Nothing.\r\npublic func f() {}"
        let result = DocCImplicitVoidReturnsRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
        #expect(result.first?.location.character == 1)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try DocCImplicitVoidReturnsRule(configuration: ["severity": "error"])
        let source = "/// - Returns: Nothing.\npublic func f() {}"
        #expect(rule.validate(file: SwiftLintFile(contents: source)).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: DocCImplicitVoidReturnsRule.identifier)) {
            try DocCImplicitVoidReturnsRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        /// - Returns: First completion.
        public func first() {}
        // swiftlint:disable docc_implicit_void_returns
        /// - Returns: Hidden completion.
        public func disabled() {}
        // swiftlint:enable docc_implicit_void_returns
        /// - Returns: Last completion.
        public func last() {}
        """
        let config = try #require(makeConfig(nil, DocCImplicitVoidReturnsRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 7])
    }

    @Test
    func lineScopedDisableAppliesToDocumentationLine() throws {
        let source = """
        // swiftlint:disable:next docc_implicit_void_returns
        /// - Returns: Hidden completion.
        public func first() {}
        /// - Returns: Last completion.
        public func last() {}
        """
        let config = try #require(makeConfig(nil, DocCImplicitVoidReturnsRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 4)
    }
}
