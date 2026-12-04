@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ExplicitDisableRuleIdentifiersTests {
    @Test
    func allCannotSuppressItsOwnDiagnosticButANamedExceptionCan() throws {
        let config = try #require(makeConfig(nil, ExplicitDisableRuleIdentifiersRule.identifier,
                                             skipDisableCommandTests: true))
        let source = """
            // swiftlint:disable:next explicit_disable_rule_identifiers
            // swiftlint:disable all
            func work() {}
            // swiftlint:enable all
            // swiftlint:disable:this all
            """
        let findings = violations(Example(code: source), config: config)
        #expect(findings.count == 1)
        #expect(findings.first?.location.line == 5)
    }

    @Test
    func recognizesRealCommentsAndTheNativeCommandGrammar() {
        let source = """
            let emoji = "😀" // swiftlint:disable:this all
            /// swiftlint:disable all
            // swiftlint:disable:unknown all
            // swiftlint:disable identifier_name - all identifiers in this file
            """
        let findings = ExplicitDisableRuleIdentifiersRule().validate(file: SwiftLintFile(contents: source))
        #expect(findings.count == 1)
        #expect(findings.first?.location.character == 21)
    }
}
