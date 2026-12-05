@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct IdenticalLiteralRandomBoundsRuleTests {
    @Test(arguments: [
        "Int.random(in: 0...0)",
        "let value = Int.random(in: 1...1)",
        "let value = Int.random(in: 12 ... 12)",
    ])
    func reportsTheSelectedWrittenForms(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = IdenticalLiteralRandomBoundsRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.severity == .warning)
    }

    @Test(arguments: [
        "Int.random(in: 0...1)",
        "Int.random(in: 1..<1)",
        "Int.random(in: -1 ... -1)",
        "Int.random(in: 0x1...0x1)",
        "Int.random(in: 1_000...1_000)",
        "Int.random(in: 01...01)",
        "Int.random(in: (1...1))",
        "Int.random(in: lower...lower)",
        "Int.random(in: 1...1, using: &generator)",
        "Swift.Int.random(in: 1...1)",
        "Other.random(in: 1...1)",
        "Int.random(in: 1 /* note */ ... 1)",
        "Int.random(in: 1...1) // explanation",
        "@MainActor func f() { _ = Int.random(in: 1...1) }",
        "#example(Int.random(in: 1...1))",
        "Int.random(in: 1...1",
    ])
    func skipsOutsideTheSelectedScope(source: String) {
        #expect(IdenticalLiteralRandomBoundsRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func skipsTrailingCommaInOtherwiseEligibleCall() {
        let file = SwiftLintFile(contents: "Int.random(in: 1...1,)")
        #expect(!file.syntaxTree.hasError)
        #expect(IdenticalLiteralRandomBoundsRule().validate(file: file).isEmpty)
    }

    @Test
    func skipsCommentAttachedImmediatelyBeforeTheCall() throws {
        let file = SwiftLintFile(contents: "// intentional\nInt.random(in: 1...1)")
        #expect(!file.syntaxTree.hasError)
        let call = try #require(file.syntaxTree.statements.first?.item.as(FunctionCallExprSyntax.self))
        let first = try #require(call.firstToken(viewMode: .sourceAccurate))
        #expect(first.leadingTrivia.containsComments)
        #expect(IdenticalLiteralRandomBoundsRule().validate(file: file).isEmpty)
    }

    @Test
    func writtenNameDoesNotProveStandardSymbolResolution() {
        let source = """
        struct Int {
            static func random(in bounds: ClosedRange<Swift.Int>) -> Swift.Int { bounds.lowerBound }
        }
        let value = Int.random(in: 1...1)
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(IdenticalLiteralRandomBoundsRule().validate(file: file).count == 1)
    }

    @Test
    func writtenOperatorDoesNotProveStandardRangeSemantics() {
        let source = """
        struct Bound: ExpressibleByIntegerLiteral {
            init(integerLiteral value: Swift.Int) {}
        }
        func ... (left: Bound, right: Bound) -> Bound { left }
        struct Int { static func random(in bounds: Bound) -> Swift.Int { 0 } }
        let value = Int.random(in: 1...1)
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(IdenticalLiteralRandomBoundsRule().validate(file: file).count == 1)
    }

    @Test
    func checksAllConditionalBranches() {
        let source = "#if DEBUG\nlet a = Int.random(in: 0...0)\n#else\nlet b = Int.random(in: 1...1)\n#endif"
        let result = IdenticalLiteralRandomBoundsRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() {
        let source = "// header\r\nlet emoji = \"😀\"; let value = Int.random(in: 1...1)\r\n"
        let result = IdenticalLiteralRandomBoundsRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 31)
    }

    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "Int.random(in: 1...1)")
        let rule = try IdenticalLiteralRandomBoundsRule(configuration: ["severity": "error"])
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: IdenticalLiteralRandomBoundsRule.identifier)) {
            try IdenticalLiteralRandomBoundsRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        let first = Int.random(in: 1...1)
        // swiftlint:disable identical_literal_random_bounds
        let disabled = Int.random(in: 1...1)
        // swiftlint:enable identical_literal_random_bounds
        let last = Int.random(in: 1...1)
        """
        let config = try #require(makeConfig(nil, IdenticalLiteralRandomBoundsRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
