@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct VariableShadowingRuleTests {
    @Test
    func flagsCompoundPatternsWithParameterCheckingEnabled() {
        let cases = VariableShadowingRule.description
            .with(nonTriggeringExamples: #examples([
                "func consume(_ value: Int?) { if let value { print(value) } }",
                "func f(_ value: Int, _ event: Event) { if case .id(let item) = event { print(item, value) } }",
            ]))
            .with(triggeringExamples: #examples([
                "func f(_ value: Int, _ e: Event) { switch e { case .id(let ↓value): print(value) } }",
                "func f(_ value: Int, _ e: Event) { if case let .id(↓value) = e { print(value) } }",
                """
                func f(_ value: Int, _ e: Event) {
                    if case .id(let ↓value) = e {
                        if case .id(let value) = e { print(value) }
                    }
                }
                """,
                """
                func f(_ value: Int, _ e: Event) {
                    switch e {
                    case makeEvent({ if case .id(let ↓value) = e { return value }; return 0 }()): break
                    default: break
                    }
                }
                """,
                "func f(_ value: Int, _ events: [Event]) { for case .id(let ↓value) in events { print(value) } }",
            ]))
        verifyRule(cases, ruleConfiguration: ["ignore_parameters": false])
    }
}
