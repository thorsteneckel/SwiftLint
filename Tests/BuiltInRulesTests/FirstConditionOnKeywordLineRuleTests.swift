@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FirstConditionOnKeywordLineRuleTests {
    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "if\n    ready {}")
        let defaultRule = FirstConditionOnKeywordLineRule()
        let errorRule = try FirstConditionOnKeywordLineRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: FirstConditionOnKeywordLineRule.identifier)) {
            try FirstConditionOnKeywordLineRule(configuration: ["severity": "invalid"])
        }
    }

    @Test(arguments: ["\n", "\r", "\r\n"])
    func reportsPhysicalNewlineForms(newline: String) {
        let source = "if" + newline + "    ready {}"
        let violations = FirstConditionOnKeywordLineRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        if newline == "\n" {
            #expect(violations.first?.location.line == 2)
        }
        if newline != "\r" {
            #expect(violations.first?.location.character == 5)
        }
    }

    @Test
    func excludesCommentsInTheGap() {
        let source = """
        if /* rationale */
            ready {}
        if
            // rationale
            ready {}
        """
        #expect(FirstConditionOnKeywordLineRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: [
        "if\n    let value = optional {}",
        "if\n    case .some(let value) = optional {}",
        "if\n    #available(macOS 13, *) {}",
        "if\n    !ready {}",
        "if\n    object.ready {}",
        "if\n    ready() {}",
        "if\n    ready, another {}",
        "if\n    ready && another {}",
        "if\n    true {}",
        "guard\n    let value = optional, ready else { return }",
    ])
    func reportsFirstTokenOfExpressionsBindingsAndLists(source: String) {
        let violations = FirstConditionOnKeywordLineRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 2)
        #expect(violations.first?.location.character == 5)
    }

    @Test(arguments: [
        "if\n    #predicate() {}",
        "if\n    ready, #predicate() {}",
        "let value = #example({ if\n    ready {} })",
        "#example({ if\n    ready {} })",
        "@available(*, deprecated) func f() { if\n    ready {} }",
        "@Example struct S { func f() { if\n    ready {} } }",
        "let body = { @Sendable in if\n    ready {} }",
    ])
    func skipsMacroAndAttributedContexts(source: String) {
        #expect(FirstConditionOnKeywordLineRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        if
            ready {}
        // swiftlint:disable first_condition_on_keyword_line
        if
            let value = optional {}
        // swiftlint:enable first_condition_on_keyword_line
        guard
            ready else { return }
        """
        let configuration = try #require(makeConfig(nil, FirstConditionOnKeywordLineRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 8])
    }

    @Test
    func usesPhysicalLinesWithSourceLocationDirectives() {
        let source = """
        #sourceLocation(file: "virtual.swift", line: 42)
        if
            ready {}
        #sourceLocation()
        if ready {}
        """
        let violations = FirstConditionOnKeywordLineRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
    }

    @Test
    func checksEachConditionalCompilationBranch() {
        let source = """
        #if FIRST
        if
            ready {}
        #else
        while
            ready { break }
        #endif
        """
        let violations = FirstConditionOnKeywordLineRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [3, 6])
    }
}
