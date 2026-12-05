@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ImmediatelyInvokedClosureRuleTests {
    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "func f() { let x = { 1 }() }")
        let defaultRule = ImmediatelyInvokedClosureRule()
        let errorRule = try ImmediatelyInvokedClosureRule(configuration: ["severity": "error"])
        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: ImmediatelyInvokedClosureRule.identifier)) {
            try ImmediatelyInvokedClosureRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func checksClosuresInDifferentContextsWithoutAssumingEquivalence() {
        let source = """
        let global = { 1 }()
        struct S { let property = { 1 }() }
        func f(value: Int) {
            let first = { work() }()
            let second = ({ (x: Int) in x + 1 })(value)
            let capture = { [value] in value }()
            let multi = { let x = 1; return x }()
            let trailing = ({ (work: () -> Int) in work() }) { 1 }
            let stored = { 1 }
            let namedCall = stored()
        }
        """
        let violations = ImmediatelyInvokedClosureRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.location.line) == [1, 2, 4, 5, 6, 7, 8])
    }

    @Test(arguments: [
        "@Example func f() { let x = { 1 }() }",
        "func f() { let x = #example({ 1 }()) }",
        "func f() { let x = { #example() }() }",
        "func f() { let x = { @MainActor in 1 }() }",
        "func f() { let x = { 1 }(",
    ])
    func skipsMacroAttributedAndMalformedContexts(source: String) {
        #expect(ImmediatelyInvokedClosureRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func disableAndEnableCommandsControlReporting() throws {
        let source = """
        func f() {
            let first = { 1 }()
            // swiftlint:disable immediately_invoked_closure
            let ignored = { 2 }()
            // swiftlint:enable immediately_invoked_closure
            let enabled = { 3 }()
        }
        """
        let config = try #require(makeConfig(nil, ImmediatelyInvokedClosureRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 6])
    }

    @Test
    func reportsUTF16Column() {
        let source = "func f() { let emoji = \"😀\"; let x = { 1 }() }"
        let violations = ImmediatelyInvokedClosureRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.character == 38)
    }
}
