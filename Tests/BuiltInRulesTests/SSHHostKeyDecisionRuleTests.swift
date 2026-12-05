import SwiftLintCore
import SwiftParser
import SwiftSyntax
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct SSHHostKeyDecisionRuleTests {
    @Test(arguments: [
        ("observe()", true),
        ("let alias = signal; observe(); return", true),
        ("if flag { observe() } else { return observe() }", true),
        ("if flag { return observe() }; observe()", true),
        ("if flag { observe() } else { reject() }", false),
        ("if flag { observe() }", false),
        ("guard flag else { return }; observe()", false),
        ("guard flag else { return observe() }; observe()", true),
        ("if consultSource() { observe() } else { observe() }", false),
        ("askUser(); observe()", false),
        ("let trusted = consultSource(); observe()", false),
        ("let key = signal; return", false),
        ("observe(); observe()", false),
        ("work { observe() }", false),
    ])
    func provesEveryPathAcknowledges(_ text: String, expected: Bool) throws {
        let source = Parser.parse(source: "func fixture() { " + text + " }")
        let method = try #require(source.statements.first?.item.as(FunctionDeclSyntax.self))
        let body = try #require(method.body)
        let flow = SSHHostKeyDecisionFlow(recognizes: { $0.calledExpression.trimmedDescription == "observe" },
                                          aliasesPromise: { $0.trimmedDescription == "signal" })
        #expect(flow.acceptsAll(body) == expected)
    }

    @Test
    func keepsUnrelatedPackageLookalikes() throws {
        let code = """
            struct MemorySignal { func record() {} }
            struct Fixture {
                func validateHostKey(hostKey: Int, validationCompletePromise signal: MemorySignal) { signal.record() }
            }
            """
        let config = try #require(makeConfig([:], "ssh_host_key_decision"))
        #expect(violations(Example(code: code), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func requiresExactSwiftMethodIdentifiersForTestExceptions() {
        #expect(makeConfig(["test_validator_usrs": ["TestServer"]], "ssh_host_key_decision") == nil)
    }
}
