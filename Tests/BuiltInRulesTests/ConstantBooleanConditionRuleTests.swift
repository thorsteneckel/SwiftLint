@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ConstantBooleanConditionRuleTests {
    @Test
    func severityConfigurationIsRespected() throws {
        let file = SwiftLintFile(contents: "if true {}")
        let defaultRule = ConstantBooleanConditionRule()
        let warningRule = try ConstantBooleanConditionRule(configuration: ["severity": "warning"])
        let errorRule = try ConstantBooleanConditionRule(configuration: ["severity": "error"])

        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(warningRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: ConstantBooleanConditionRule.identifier)) {
            try ConstantBooleanConditionRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func reportsEachCommaSeparatedConditionAtItsUngroupedPosition() {
        let file = SwiftLintFile(contents: "if ( /* c */ true), false {}")
        let violations = ConstantBooleanConditionRule().validate(file: file).sorted { $0.location < $1.location }

        #expect(violations.count == 2)
        #expect(violations.map(\.location.line) == [1, 1])
        #expect(violations.map(\.location.character) == [14, 21])
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let file = SwiftLintFile(contents: "let emoji = \"😀\"; if true {}")
        let violations = ConstantBooleanConditionRule().validate(file: file)

        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 22)
    }

    @Test
    func checksEachSyntacticConditionalCompilationBranch() {
        let contents = """
        #if FIRST
        if true {}
        #else
        if false {}
        #endif
        """
        let violations = ConstantBooleanConditionRule().validate(file: SwiftLintFile(contents: contents))
            .sorted { $0.location < $1.location }

        #expect(violations.count == 2)
        #expect(violations.map(\.location.line) == [2, 4])
        #expect(violations.map(\.location.character) == [4, 4])
    }

    @Test(arguments: [
        "if true ? false : {}",
        "if true { broken(",
        "guard false else {",
    ])
    func constructsWithSyntaxErrorsAreSkipped(contents: String) {
        let violations = ConstantBooleanConditionRule().validate(file: SwiftLintFile(contents: contents))
        #expect(violations.isEmpty)
    }
}
