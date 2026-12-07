import SwiftLintCore
import SwiftLintFramework
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct ExtraTokenSpacingRuleTests {
    @Test
    func disabledRegionsAreIgnored() throws {
        let config = try #require(makeConfig(nil, ExtraTokenSpacingRule.identifier, skipDisableCommandTests: true))
        let source = """
            // swiftlint:disable extra_token_spacing
            let  ignored = 1
            // swiftlint:enable extra_token_spacing
            let  reported = 2
            """
        let findings = violations(Example(code: source), config: config)
        #expect(findings.count == 1)
        #expect(findings.first?.location.line == 4)
    }

    @Test
    func positionsFollowUnicodeAndCRLF() throws {
        let config = try #require(makeConfig(nil, ExtraTokenSpacingRule.identifier, skipDisableCommandTests: true))
        let source = "let café = 1\r\nreturn  café"
        let finding = try #require(violations(Example(code: source), config: config).first)
        #expect(finding.location.line == 2)
        #expect(finding.location.character == 8)
    }

    @Test
    func positionAfterUnicodeOnSameLine() throws {
        let config = try #require(makeConfig(nil, ExtraTokenSpacingRule.identifier, skipDisableCommandTests: true))
        let source = "let café = 1; return   café"
        let finding = try #require(violations(Example(code: source), config: config).first)
        #expect(finding.location.line == 1)
        #expect(finding.location.character == 22)
    }

    @Test
    func specializedRulesDoNotReportTheSameGap() {
        var rules: Set<String> = [
            ExtraTokenSpacingRule.identifier,
            "comma",
            "colon",
            "operator_usage_whitespace",
            "function_name_whitespace",
        ]
        for identifier in ["condition_keyword_spacing", "closure_parameter_in_spacing"]
            where RuleRegistry.shared.rule(forID: identifier) != nil {
            rules.insert(identifier)
        }
        let config = Configuration(rulesMode: .onlyConfiguration(rules))
        let source = "func  f(a : Int,  b: Int) { if  a > b { let  result = { value  in value } } }"
        let findings = violations(Example(code: source), config: config)
        let extra = findings.filter { $0.ruleIdentifier == ExtraTokenSpacingRule.identifier }
        #expect(extra.count == 1)
        #expect(findings.filter { $0.location == extra.first?.location }.count == 1)
        for identifier in ["condition_keyword_spacing", "closure_parameter_in_spacing"]
            where rules.contains(identifier) {
            #expect(findings.filter { $0.ruleIdentifier == identifier }.count == 1)
        }
    }
}
