@testable import SwiftLintBuiltInRules
@testable import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct CompactShortFunctionSignatureRuleTests {
    @Test
    func reportsPositionAfterUnicodeAndCRLF() {
        let source = "// 😀\r\nfunc f(\r\n    a: Int\r\n) {}"
        let result = CompactShortFunctionSignatureRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 6)
    }

    @Test
    func checksProjectedWidthInclusively() throws {
        let source = "func f(\n    a: Int\n) {}"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let fits = try CompactShortFunctionSignatureRule(configuration: ["max_line_length": 19])
        let tooLong = try CompactShortFunctionSignatureRule(configuration: ["max_line_length": 18])
        #expect(fits.validate(file: file).count == 1)
        #expect(tooLong.validate(file: file).isEmpty)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func handlesPhysicalLineEndings(lineBreak: String) {
        let source = ["func f(", "    a: Int", ") {}"].joined(separator: lineBreak)
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(CompactShortFunctionSignatureRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "func f(a: Int) {}",
        "func f(\n    a: Int // explanation\n) {}",
        "func f<T>(\n    a: T\n) {}",
        "func f(\n    a: Int = 1\n) {}",
        "func f(\n    a: [Int]\n) {}",
        "@MainActor func f(\n    a: Int\n) {}",
        "public func f(\n    a: Int\n) {}",
        "func f(\n\ta: Int\n) {}",
        "#if DEBUG\nfunc f(\n    a: Int\n) {}\n#endif",
        "#example({ func f(\n    a: Int\n) {} })",
        "struct S { init(\n    a: Int\n) {} }",
        "func f(\n    a: Int",
    ])
    func skipsExcludedForms(source: String) {
        #expect(CompactShortFunctionSignatureRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func keepsPrefixAndSuffixInTheWidth() throws {
        let source = "    func f(\n        a: Int\n    ) { work() }"
        let file = SwiftLintFile(contents: source)
        let rule = try CompactShortFunctionSignatureRule(configuration: ["max_line_length": 19])
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test
    func precedingSourceLocationIsNotAnEnclosingConditional() {
        let source = """
        #sourceLocation(file: "generated.swift", line: 42)
        func f(
            a: Int
        ) {}
        #sourceLocation()
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(CompactShortFunctionSignatureRule().validate(file: file).count == 1)
    }

    @Test
    func rawCommentMarkerInSuffixStringIsConservativelySkipped() {
        let source = #"func f(\#n    a: Int\#n) { print("https://example.com") }"#
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(CompactShortFunctionSignatureRule().validate(file: file).isEmpty)
    }

    @Test
    func supportsEffectsAndUnicode() {
        let source = "func grüßen(\n    name: String\n) async throws -> Bool { true }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(CompactShortFunctionSignatureRule().validate(file: file).count == 1)
    }

    @Test
    func invalidWidthPrintsAnIssueAndRestoresTheDefault() async throws {
        let output = try await Issue.captureConsole {
            var config = CompactFunctionSignatureConfiguration<CompactShortFunctionSignatureRule>()
            try config.apply(configuration: ["max_line_length": 0])
            #expect(config.maxLineLength == 120)
        }
        #expect(output == "warning: Invalid configuration for 'compact_short_function_signature' rule. " +
                "Falling back to default.")
    }

    @Test
    func countsUnicodeGraphemesAtTheWidthBoundary() throws {
        let source = "func cafe\u{301}(\n    a: Int\n) {}"
        let projected = "func cafe\u{301}( a: Int ) {}"
        #expect(projected.count == 22)
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let fits = try CompactShortFunctionSignatureRule(configuration: ["max_line_length": projected.count])
        let tooLong = try CompactShortFunctionSignatureRule(configuration: ["max_line_length": projected.count - 1])
        #expect(fits.validate(file: file).count == 1)
        #expect(tooLong.validate(file: file).isEmpty)
    }

    @Test
    func honorsSeverityAndDisableCommands() throws {
        let source = """
        // swiftlint:disable:next compact_short_function_signature
        func f(
            a: Int
        ) {}
        """
        let file = SwiftLintFile(contents: source)
        let rule = try CompactShortFunctionSignatureRule(configuration: ["severity": "error"])
        #expect(rule.validate(file: file).first?.severity == .error)
        let config = try #require(makeConfig(nil, CompactShortFunctionSignatureRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }
}
