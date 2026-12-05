@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ShortLiteralRangeLoopRuleTests {
    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "for _ in 0..<0 {}")
        let defaultRule = ShortLiteralRangeLoopRule()
        let errorRule = try ShortLiteralRangeLoopRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: ShortLiteralRangeLoopRule.identifier)) {
            try ShortLiteralRangeLoopRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func reportsBothSpellingsAtTheLowerLiteral() {
        let source = """
        for _ in 0..<0 {}
        let emoji = "😀"; for _ in 0 ..< 1 {}
        """
        let violations = ShortLiteralRangeLoopRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 2])
        #expect(violations.map(\.location.character) == [10, 28])
    }

    @Test
    func reportsPositionAfterCRLFAndUnicode() {
        let source = "let text = 1\r\nlet emoji = \"😀\"; for _ in 0..<1 {}"
        let violation = ShortLiteralRangeLoopRule().validate(file: SwiftLintFile(contents: source)).first
        #expect(violation?.location.line == 2)
        #expect(violation?.location.character == 28)
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        for _ in 0..<0 {}
        // swiftlint:disable short_literal_range_loop
        for _ in 0..<1 {}
        // swiftlint:enable short_literal_range_loop
        for _ in 0..<1 {}
        """
        let configuration = try #require(makeConfig(nil, ShortLiteralRangeLoopRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test
    func acceptsUnknownOperatorResolutionAndControlFlow() {
        let source = """
        func ..< (lhs: Int, rhs: Int) -> [Int] { [1, 2, 3] }
        outer: for index in 0..<0 where index > 0 { break outer }
        for index in 0..<1 { if index == 0 { continue } }
        """
        let violations = ShortLiteralRangeLoopRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [2, 3])
    }

    @Test
    func excludesCommentsCompoundFormsAndMalformedLoops() {
        let sources = [
            "for _ in 0 /* note */ ..<1 {}",
            "for _ in 0 /* inside */ ..< 1 {}",
            "for _ in 0 ..< /* inside */ 1 {}",
            "for _ in (0..<1) {}",
            "for _ in 0..<limit {}",
            "for _ in 0...1 {}",
            "for _ in 0..<1 {",
        ]
        for source in sources {
            #expect(ShortLiteralRangeLoopRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
        }
    }

    @Test(arguments: [
        "for _ in 0..<1 /* outside */ {}",
        "for _ in 0..<1 // outside\n{}",
        "for _ in\n/* before */ 0..<1 {}",
        "for _ in /* before */ 0..<1 {}",
        "for _ in 0..<1\n/* outside */ {}",
    ])
    func reportsRegardlessOfCommentsOutsideSequence(source: String) {
        #expect(ShortLiteralRangeLoopRule().validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test
    func skipsAttributedAndMacroContexts() {
        let sources = [
            "@Example func f() { for _ in 0..<0 {} }",
            "let f = { @Sendable in for _ in 0..<1 {} }",
            "#example({ for _ in 0..<1 {} })",
        ]
        for source in sources {
            #expect(ShortLiteralRangeLoopRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
        }
    }
}
