@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct OneSidedRangeLineBreakRuleTests {
    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "let range = start...\nboundary()")
        let defaultRule = OneSidedRangeLineBreakRule()
        let errorRule = try OneSidedRangeLineBreakRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: OneSidedRangeLineBreakRule.identifier)) {
            try OneSidedRangeLineBreakRule(configuration: ["severity": "invalid"])
        }
    }

    @Test(arguments: ["\n", "\r", "\r\n"])
    func checksPhysicalLineBreaks(newline: String) {
        let source = "let range = start..." + newline + "    boundary()"
        let violations = OneSidedRangeLineBreakRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
    }

    @Test(arguments: ["\n", "\r", "\r\n"])
    func checksTypedBindingsWithPhysicalLineBreaks(newline: String) {
        for declaration in [
            "let range: PartialRangeFrom<Int> = start...",
            "var range: PartialRangeFrom<Int>? = start...",
            "let range: (Swift.PartialRangeFrom<Int>)? = start...",
        ] {
            let source = declaration + newline + "    boundary()"
            let violations = OneSidedRangeLineBreakRule().validate(file: SwiftLintFile(contents: source))
            #expect(violations.count == 1)
            #expect(violations.first?.location.line == 1)
        }
    }

    @Test(arguments: [
        "let range: /* note */ PartialRangeFrom<Int> = start...\nboundary()",
        "let range: PartialRangeFrom</* note */ Int> = start...\nboundary()",
        "let range: PartialRangeFrom<Int> /* note */ = start...\nboundary()",
        "let range: PartialRangeFrom<Int> = start...\nboundary(1)",
        "let range: PartialRangeFrom<Int> = (start...)\nboundary()",
    ])
    func skipsTypedBindingsWithCommentsOrUnsupportedShapes(source: String) {
        #expect(OneSidedRangeLineBreakRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func disableAndEnableCommandsControlTypedBindings() throws {
        let source = """
        let first: PartialRangeFrom<Int> = start...
        firstBoundary()
        // swiftlint:disable one_sided_range_line_break
        let ignored: PartialRangeFrom<Int> = start...
        ignoredBoundary()
        // swiftlint:enable one_sided_range_line_break
        let enabledAgain: PartialRangeFrom<Int> = start...
        lastBoundary()
        """
        let configuration = try #require(makeConfig(nil, OneSidedRangeLineBreakRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 7])
    }

    @Test(arguments: [
        "let body = { let range = start...\nboundary() }",
        "let body = { (value: Int) in let range: PartialRangeFrom<Int> = value...\nboundary() }",
        "let body = { if ready { let range = start...\nboundary() } }",
    ])
    func reportsInsideUnattributedClosureBodies(source: String) {
        let violations = OneSidedRangeLineBreakRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
    }

    @Test(arguments: [
        "@available(*, deprecated) func work() { let range = start...\nboundary() }",
        "@MainActor struct S { func work() { let range = start...\nboundary() } }",
        "@Example let body = { let range = start...\nboundary() }",
        "let body = { @Sendable in let range = start...\nboundary() }",
        "#example { let range = start...\nboundary() }",
        "let body = { let range = start...\nboundary()",
    ])
    func skipsAttributedMacroAndIncompleteContexts(source: String) {
        #expect(OneSidedRangeLineBreakRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: ["\r \n", "\r\t\n", "\n \r", "\n\n"])
    func ignoresAdditionalPhysicalLines(newline: String) {
        let source = "let range = start..." + newline + "    boundary()"
        #expect(OneSidedRangeLineBreakRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "let emoji = \"😀\"; let range = start...\nboundary()"
        let violations = OneSidedRangeLineBreakRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 36)
    }

    @Test
    func excludesCommentsAndOtherCallShapes() {
        let source = """
        let first = start...
        boundary()
        let grouped = (start...)
        boundary()
        let commented = start... // note
        boundary()
        let withArgument = start...
        boundary(1)
        let second = start...
        other()
        """
        let violations = OneSidedRangeLineBreakRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 9])
    }

    @Test(arguments: [
        "let /* note */ range = start...\nboundary()",
        "let range /* note */ = start...\nboundary()",
        "let range = /* note */ start...\nboundary()",
    ])
    func ignoresCommentsAttachedToDeclaration(source: String) {
        #expect(OneSidedRangeLineBreakRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: [
        ("// note\n", 2),
        ("let previous = 1\n// note\n", 3),
        ("/* 👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦 */\n", 2),
        ("#!/usr/bin/env swift\n", 2),
    ])
    func permitsLeadingCommentOrShebang(prefix: String, line: Int) {
        let source = prefix + "let range = start...\nboundary()"
        let violations = OneSidedRangeLineBreakRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == line)
    }

    @Test
    func permitsCommentOnEarlierUnrelatedStatement() {
        let source = "let previous = 1 // note\nlet range = start...\nboundary()"
        let violations = OneSidedRangeLineBreakRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 2)
    }

    @Test
    func skipsIncompleteContainingBody() {
        let source = "func work() { let range = start...\nboundary()"
        #expect(OneSidedRangeLineBreakRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }
}
