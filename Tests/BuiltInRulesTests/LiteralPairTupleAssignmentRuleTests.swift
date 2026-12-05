@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct LiteralPairTupleAssignmentRuleTests {
    @Test(arguments: [
        "func f() { (left, right) = (1, 2) }",
        "func f() { (left, right) = (0, 0) }",
        "func f() { (left, right) = (0x1, 2_000) }",
        "func f() { var left = 0; var right = 0; (right, left) = (1, 2) }",
    ])
    func reportsSelectedWrittenForms(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(LiteralPairTupleAssignmentRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "func f() { let (left, right) = (1, 2) }",
        "func f() { (left, left) = (1, 2) }",
        "func f() { (left, _) = (1, 2) }",
        "func f() { (left, right) = (right, left) }",
        "func f() { (self.left, right) = (1, 2) }",
        "func f() { (values[index], right) = (1, 2) }",
        "func f() { (left, right) = (-1, 2) }",
        "func f() { (left, right) = (1 + 1, 2) }",
        "func f() { (left, right) = (compute(), 2) }",
        "func f() { (left, (right, last)) = (1, (2, 3)) }",
        "func f() { (left, right, last) = (1, 2, 3) }",
        "func f() { (left, /* note */ right) = (1, 2) }",
        "@MainActor func f() { (left, right) = (1, 2) }",
        "func f() { #example({ (left, right) = (1, 2) }) }",
        "let text = \"(left, right) = (1, 2)\"",
    ])
    func ignoresOtherOrAmbiguousForms(source: String) {
        #expect(LiteralPairTupleAssignmentRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func writtenNamesCanReferToPropertiesWithSetters() {
        let source = """
        class S {
            var left: Int { get { 0 } set {} }
            var right: Int { get { 0 } set {} }
            func f() { (left, right) = (1, 2) }
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(LiteralPairTupleAssignmentRule().validate(file: file).count == 1)
    }

    @Test
    func commentsBeforeTheStatementDoNotSuppressIt() {
        let source = "func f() {\n// Review this assignment.\n(left, right) = (1, 2)\n}"
        let result = LiteralPairTupleAssignmentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
    }

    @Test
    func skipsMalformedAssignment() {
        let file = SwiftLintFile(contents: "func f() { (left, right) = (1, )")
        #expect(file.syntaxTree.hasError)
        #expect(LiteralPairTupleAssignmentRule().validate(file: file).isEmpty)
    }

    @Test
    func checksAllConditionalBranches() {
        let source = "func f() {\n#if FIRST\n(a, b) = (1, 2)\n#else\n(c, d) = (3, 4)\n#endif\n}"
        let result = LiteralPairTupleAssignmentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [3, 5])
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() {
        let source = "// header\r\nfunc f() { let emoji = \"😀\"; (left, right) = (1, 2) }\r\n"
        let result = LiteralPairTupleAssignmentRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 30)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try LiteralPairTupleAssignmentRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "func f() { (left, right) = (1, 2) }")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: LiteralPairTupleAssignmentRule.identifier)) {
            try LiteralPairTupleAssignmentRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func first() { (a, b) = (1, 2) }
        // swiftlint:disable literal_pair_tuple_assignment
        func disabled() { (c, d) = (3, 4) }
        // swiftlint:enable literal_pair_tuple_assignment
        func last() { (e, f) = (5, 6) }
        """
        let config = try #require(makeConfig(nil, LiteralPairTupleAssignmentRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
