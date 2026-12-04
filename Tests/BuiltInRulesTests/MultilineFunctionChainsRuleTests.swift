@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct MultilineFunctionChainsRuleTests {
    @Test
    func onlyAfterMultilineClosures() {
        let examples = MultilineFunctionChainsRule.description
            .with(nonTriggeringExamples: #examples([
                "let x = produce {\n  1\n}\n.next()",
                "let x = produce { 1 }.next()",
                "let x = produce(\n  1\n).next()",
                "let x = produce {\n  1\n}[0].next()",
                "let x = produce {\n  1\n}.count",
                "let x = produce({\n  1\n}, fallback: 2).next()",
            ]))
            .with(triggeringExamples: #examples([
                "let x = produce({\n  1\n})↓.next()",
                "let x = (items.map {\n  $0 + 1\n})↓.reduce(0, +)",
                "let x = produce { 1 } completion: {\n  finish()\n}↓.next()",
            ]))
        verifyRule(examples, ruleConfiguration: ["only_after_multiline_closures": true])
    }

    @Test
    func retainsScalarSeverityConfiguration() throws {
        var config = MultilineFunctionChainsConfiguration()
        try config.apply(configuration: "error")
        #expect(config.severity == .error)
        #expect(!config.onlyAfterMultilineClosures)
    }
}
