@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct OptionalChainLengthRuleTests {
    @Test
    func appliesDefaultThreshold() {
        let rule = OptionalChainLengthRule()
        #expect(rule.validate(file: SwiftLintFile(contents: "let x = root?.a?.b?.c")).isEmpty)
        let result = rule.validate(file: SwiftLintFile(contents: "let x = root?.a?.b?.c?.d"))
        #expect(result.count == 1)
        #expect(result.first?.severity == .warning)
        #expect(result.first?.location.character == 13)
    }

    @Test
    func checksThresholdAndSeverity() throws {
        let rule = try OptionalChainLengthRule(configuration: ["warning": 2, "error": 3])
        #expect(rule.validate(file: SwiftLintFile(contents: "let x = root?.a?.b")).isEmpty)
        let warning = rule.validate(file: SwiftLintFile(contents: "let x = root?.a?.b?.c"))
        #expect(warning.count == 1)
        #expect(warning.first?.severity == .warning)
        #expect(warning.first?.reason.contains("3 explicit optional steps") == true)
        let error = rule.validate(file: SwiftLintFile(contents: "let x = root?.a?.b?.c?.d"))
        #expect(error.count == 1)
        #expect(error.first?.severity == .error)
    }

    @Test
    func measuresReceiverSpinesAndIndependentArguments() throws {
        let rule = try OptionalChainLengthRule(configuration: ["warning": 2])
        let source = "let x = root?.find(other?.a?.b?.c)?.next?.value"
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.allSatisfy { $0.reason.contains("3 explicit optional steps") })
    }

    @Test(arguments: [
        "let x = root?.member.direct.member",
        "let x = (root?.a)?.b",
        "let x = root?.a!.b?.c",
        "let x = root?.find(other?.a?.b)",
        "let x = try? root?.a?.b",
        "let x: String? = nil",
        "let x = #example(root?.a?.b?.c)",
        "@Example var x = root?.a?.b?.c",
        "let x = { @MainActor in root?.a?.b?.c }",
    ])
    func respectsBoundariesAndExcludedContexts(source: String) throws {
        let rule = try OptionalChainLengthRule(configuration: ["warning": 2])
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func countsOptionalCallsAndSubscripts() throws {
        let rule = try OptionalChainLengthRule(configuration: ["warning": 2])
        let file = SwiftLintFile(contents: "let x = root?()?.child?[0]?.name")
        #expect(rule.validate(file: file).count == 1)
    }

    @Test
    func reportsPositionsAcrossUnicodeAndCRLF() throws {
        let rule = try OptionalChainLengthRule(configuration: ["warning": 2])
        let source = "let a = \"😀\"; let b = root?.a?.b?.c\r\nlet c = other?.d?.e?.f"
        let result = rule.validate(file: SwiftLintFile(contents: source)).sorted { $0.location < $1.location }
        #expect(result.map(\.location.line) == [1, 2])
        #expect(result.map(\.location.character) == [27, 14])
    }

    @Test
    func validatesConfiguration() throws {
        #expect(throws: Issue.invalidConfiguration(ruleID: OptionalChainLengthRule.identifier)) {
            try OptionalChainLengthRule(configuration: ["warning": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        let first = root?.a?.b?.c
        // swiftlint:disable optional_chain_length
        let ignored = root?.a?.b?.c
        // swiftlint:enable optional_chain_length
        let last = root?.a?.b?.c
        """
        let config = try #require(makeConfig(["warning": 2], OptionalChainLengthRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
