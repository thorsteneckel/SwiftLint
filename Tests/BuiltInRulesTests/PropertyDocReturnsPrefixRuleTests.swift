@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct PropertyDocReturnsPrefixRuleTests {
    @Test(arguments: [
        "struct Box {\n/// Returns the value.\nvar value: Int { 1 }\n}",
        "struct Box {\n/// Returns the count.\nprivate let count = 1\n}",
        "extension Box {\n/// Returns 1 item.\nvar count: Int { 1 }\n}",
        "struct Outer { struct Inner {\n/// Returns a value.\nvar value: Int { 1 }\n} }",
    ])
    func reportsAttachedSingleLine(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(PropertyDocReturnsPrefixRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "struct Box {\n/// Returns value.\n/// Details.\nvar value: Int { 1 }\n}",
        "struct Box {\n/// Description.\n/// Returns value.\nvar value: Int { 1 }\n}",
        "struct Box {\n/** Description. */\n/// Returns value.\nvar value: Int { 1 }\n}",
        "struct Box {\n/// Returns value.\n\nvar value: Int { 1 }\n}",
        "struct Box {\n/// Returns value.\n// explanation\nvar value: Int { 1 }\n}",
        "struct Box {\n// Returns value.\nvar value: Int { 1 }\n}",
        "struct Box {\n//// Returns value.\nvar value: Int { 1 }\n}",
        "struct Box {\n/// returns value.\nvar value: Int { 1 }\n}",
        "struct Box {\n/// Returns \nvar value: Int { 1 }\n}",
        "struct Box {\n/// Returns  value.\nvar value: Int { 1 }\n}",
        "struct Box {\n/// Returns `value`.\nvar value: Int { 1 }\n}",
        "struct Box {\n/// Returns café.\nvar value: Int { 1 }\n}",
        "struct Box {\n/// Returns value.\nfunc value() -> Int { 1 }\n}",
        "struct Box {\n/// Returns value.\nsubscript(i: Int) -> Int { i }\n}",
        "/// Returns value.\nvar value: Int { 1 }",
        "func f() {\n/// Returns value.\nlet value = 1\n}",
        "func f() { struct Local {\n/// Returns value.\nvar value: Int { 1 }\n} }",
        "struct Box {\n/// Returns value.\nvar first = 1, second = 2\n}",
        "struct Box {\n/// Returns value.\n@Example var value: Int { 1 }\n}",
        "@MainActor struct Box {\n/// Returns value.\nvar value: Int { 1 }\n}",
        "struct Box {\n#if DEBUG\n/// Returns value.\nvar value: Int { 1 }\n#endif\n}",
        "let value = #example({ struct Box {\n/// Returns value.\nvar value: Int { 1 }\n} })",
    ])
    func skipsOtherOrAmbiguousForms(source: String) {
        #expect(PropertyDocReturnsPrefixRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func triviaIsAttachedToEachDeclarationSeparately() {
        let source = """
        struct Box {
            /// Returns the first value.
            var first: Int { 1 }
            // Separate note.
            /// Returns the second value.
            var second: Int { 2 }
        }
        """
        let result = PropertyDocReturnsPrefixRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 5])
    }

    @Test
    func reportsPositionAfterUnicodeOnCRLFSource() {
        let source = "// 😀\r\nstruct Box {\r\n    /// Returns the value.\r\n    var value: Int { 1 }\r\n}"
        let result = PropertyDocReturnsPrefixRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
        #expect(result.first?.location.character == 5)
    }

    @Test
    func checksPropertiesContainingConditionalCompilationAndMacros() {
        let source = """
        struct Box {
            /// Returns the first value.
            var first: Int {
                #if DEBUG
                return 1
                #else
                return 2
                #endif
            }
            /// Returns the second value.
            var second: Int { #example() }
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = PropertyDocReturnsPrefixRule().validate(file: file)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 10])
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try PropertyDocReturnsPrefixRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "struct Box {\n/// Returns value.\nvar value: Int { 1 }\n}")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: PropertyDocReturnsPrefixRule.identifier)) {
            try PropertyDocReturnsPrefixRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        struct Box {
        /// Returns the first value.
        var first: Int { 1 }
        // swiftlint:disable property_doc_returns_prefix
        /// Returns the disabled value.
        var disabled: Int { 2 }
        // swiftlint:enable property_doc_returns_prefix
        /// Returns the last value.
        var last: Int { 3 }
        }
        """
        let config = try #require(makeConfig(nil, PropertyDocReturnsPrefixRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 8])
    }

    @Test
    func lineScopedCommandsApplyAtTheDocumentationLine() throws {
        let source = """
        struct Box {
        // swiftlint:disable:next property_doc_returns_prefix
        /// Returns the first value.
        var first: Int { 1 }
        /// Returns the second value.
        var second: Int { 2 } // swiftlint:disable:this property_doc_returns_prefix
        }
        """
        let config = try #require(makeConfig(nil, PropertyDocReturnsPrefixRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 1)
        #expect(result.compactMap(\.location.line).sorted() == [5])
    }
}
