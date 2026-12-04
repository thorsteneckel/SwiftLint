@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct TernaryConditionParensRuleTests {
    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "let result = (ready) ? yes : no")
        let defaultRule = TernaryConditionParensRule()
        let errorRule = try TernaryConditionParensRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: TernaryConditionParensRule.identifier)) {
            try TernaryConditionParensRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "let emoji = \"😀\"; let result = (ready) ? yes : no"
        let violations = TernaryConditionParensRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 32)
    }

    @Test
    func checksSupportedConditionsInsideNestedTernaries() {
        let source = """
        let first = (ready) ? yes : no
        let grouped = ((ready)) ? yes : no
        let compound = (a && b) ? yes : no
        let comment = (ready /* note */) ? yes : no
        let nested = (ready) ? (a ? b : c) : no
        let outer = outer ? ((ready) ? yes : no) : other
        let second = (valid) ? left : right
        """
        let violations = TernaryConditionParensRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 3, 5, 6, 7])
    }

    @Test
    func supportsCallsMembersComparisonsAndArbitraryBranches() {
        let source = """
        let first = (ready()) ? yes() : no()
        let second = (object.ready) ? 1 : 0
        let third = (!ready) ? yes : object.no
        let fourth = (count > 0) ? true : false
        let nestedArgument = (check(a + b)) ? yes : no
        let nestedBase = ((a + b).ready) ? yes : no
        let custom = (a <~> b) ? yes : no
        let trailing = (check { value }) ? yes : no
        """
        let violations = TernaryConditionParensRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 2, 3, 4, 5, 6])
    }

    @Test
    func ignoresMacroContextsAndBrokenTernaries() {
        let source = """
        let first = #example((ready) ? yes : no)
        let argument = (check(#example())) ? yes : no
        let column = (check(#column)) ? yes : no
        @Wrapper var annotated = (ready) ? yes : no
        @Example func work() { let nested = (ready) ? yes : no }
        let closure = { @Sendable in (ready) ? yes : no }
        let broken = (ready) ? yes :
        """
        #expect(TernaryConditionParensRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksEachConditionalCompilationBranch() {
        let source = """
        #if FIRST
        let first = (ready) ? yes : no
        #else
        let second = (valid) ? left : right
        #endif
        """
        let violations = TernaryConditionParensRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [2, 4])
    }
}
