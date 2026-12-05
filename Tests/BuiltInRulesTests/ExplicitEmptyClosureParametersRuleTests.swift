@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ExplicitEmptyClosureParametersRuleTests {
    @Test
    func severityConfigurationIsRespected() throws {
        let file = SwiftLintFile(contents: "let action = { () in work() }")
        let defaultRule = ExplicitEmptyClosureParametersRule()
        let errorRule = try ExplicitEmptyClosureParametersRule(configuration: ["severity": "error"])

        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: ExplicitEmptyClosureParametersRule.identifier)) {
            try ExplicitEmptyClosureParametersRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func disableCommandsOnlySuppressTheSpecifiedLines() throws {
        let source = """
        let first = { () in work() }
        // swiftlint:disable:next explicit_empty_closure_parameters
        let ignored = { () in work() }
        let second = { () in work() }
        // swiftlint:disable explicit_empty_closure_parameters
        let alsoIgnored = { () in work() }
        // swiftlint:enable explicit_empty_closure_parameters
        let third = { () in work() }
        """
        let configuration = try #require(makeConfig(nil, ExplicitEmptyClosureParametersRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)

        #expect(result.count == 3)
        #expect(result.compactMap(\.location.line).sorted() == [1, 4, 8])
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "let emoji = \"😀\"; let action = { () in work() }"
        let result = ExplicitEmptyClosureParametersRule().validate(file: SwiftLintFile(contents: source))

        #expect(result.count == 1)
        #expect(result.first?.location.line == 1)
        #expect(result.first?.location.character == 34)
    }

    @Test
    func detectsSignaturesAfterCRLF() {
        let source = "let prefix = 0\r\nlet action = { () in work() }"
        let result = ExplicitEmptyClosureParametersRule().validate(file: SwiftLintFile(contents: source))

        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 16)
    }

    @Test
    func commentsDoNotChangeTheReportedParenthesis() {
        let source = "let action = { /* before */ ( /* inside */ ) /* after */ in work() }"
        let result = ExplicitEmptyClosureParametersRule().validate(file: SwiftLintFile(contents: source))

        #expect(result.count == 1)
        #expect(result.first?.location.line == 1)
        #expect(result.first?.location.character == 29)
    }

    @Test
    func validNestedClosureIsCheckedInsideAnIncompleteOuterClosure() {
        let source = "let action = { () in let inner = { () in work() }; bad( }"
        let result = ExplicitEmptyClosureParametersRule().validate(file: SwiftLintFile(contents: source))

        #expect(result.count == 1)
        #expect(result.first?.location.line == 1)
        #expect(result.first?.location.character == 36)
    }

    @Test
    func malformedNestedClosureAlsoSuppressesTheContainingClosure() {
        let source = "let action = { () in let inner = { () in bad( }; inner() }"
        let result = ExplicitEmptyClosureParametersRule().validate(file: SwiftLintFile(contents: source))

        #expect(result.isEmpty)
    }
}
