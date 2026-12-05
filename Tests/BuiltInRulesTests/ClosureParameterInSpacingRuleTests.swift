@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ClosureParameterInSpacingRuleTests {
    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "let f = { value  in value }")
        let defaultRule = ClosureParameterInSpacingRule()
        let errorRule = try ClosureParameterInSpacingRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test(arguments: [("value", 17), ("_", 13)])
    func reportsNamedAndWildcardParameters(parameter: String, column: Int) {
        let source = "let f = { \(parameter)  in 0 }"
        let violations = ClosureParameterInSpacingRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == column)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: ClosureParameterInSpacingRule.identifier)) {
            try ClosureParameterInSpacingRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        let first = { value  in value }
        // swiftlint:disable closure_parameter_in_spacing
        let ignored = { value  in value }
        // swiftlint:enable closure_parameter_in_spacing
        let enabledAgain = { value  in value }
        """
        let configuration = try #require(makeConfig(nil, ClosureParameterInSpacingRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "let emoji = \"😀\"; let f = { value  in value }"
        let violations = ClosureParameterInSpacingRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 35)
    }

    @Test
    func onlyChecksSimpleHorizontalSpacing() {
        let source = """
        let first = { value  in value }
        let one = { value in value }
        let tab = { value\tin value }
        let typed = { (value: Int)  in value }
        let multiple = { first, second  in first }
        let comment = { value /* comment */  in value }
        let second = { item   in item }
        """
        let violations = ClosureParameterInSpacingRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 7])
    }

    @Test
    func ignoresMacroContextsAndBrokenClosures() {
        let source = """
        #example({ value  in value })
        let broken = { value  in value
        """
        #expect(ClosureParameterInSpacingRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksEachConditionalCompilationBranch() {
        let source = """
        #if FIRST
        let first = { value  in value }
        #else
        let second = { item  in item }
        #endif
        """
        let violations = ClosureParameterInSpacingRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [2, 4])
    }
}
