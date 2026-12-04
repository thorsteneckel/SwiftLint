import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct NonTriggeringExampleMarkerRuleTests {
    @Test
    func checksOnlyMarkersInStaticallyKnownExampleCode() throws {
        let config = try #require(makeConfig(nil, "non_triggering_example_marker"))
        let source = ##"""
            import SwiftLintCore
            let rule = RuleDescription(nonTriggeringExamples: #examples([
                "let ↓item = makeItem()",
                "print(\"↓\")",
                "/* ↓ */ call() // ↓",
                #"let pattern = #/↓/#"#,
                Example(code: "↓call()").skipDisableCommandTest(),
                "let ↓x = 0".asExample(),
                "let \(dynamic) = ↓value",
                #"print("↓")"#,
                "/* outer /* ↓ */ outer */ let ↓x = 0",
                "infix operator ↓; let x = lhs ↓ rhs",
            ]))
            let other = Other.RuleDescription(nonTriggeringExamples: #examples(["↓call()"]))
            let trigger = RuleDescription(triggeringExamples: #examples(["↓call()"]))
            """##
        #expect([source].violations(config: config).compactMap(\.location.line).sorted() == [3, 7, 8, 11])
    }

    @Test
    func resolvesTheRuleDescriptionContext() throws {
        let config = try #require(makeConfig(nil, "non_triggering_example_marker"))
        let source = #"""
            struct CustomLintRule: Rule {
                static let description = RuleDescription(nonTriggeringExamples: [Example(code: "↓call()")])
            }
            struct Other {
                let description = RuleDescription(nonTriggeringExamples: [Example(code: "↓call()")])
            }
            """#
        #expect([source].violations(config: config).compactMap(\.location.line) == [2])

        let shadowed = #"""
            import SwiftLintCore
            struct RuleDescription {}
            let local = RuleDescription(nonTriggeringExamples: [Example(code: "↓call()")])
            let qualified = SwiftLintCore.RuleDescription(nonTriggeringExamples: [Example(code: "↓call()")])
            """#
        #expect([shadowed].violations(config: config).compactMap(\.location.line) == [4])
    }
}
