import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct ColonRuleTests {
    @Test
    func colonWithFlexibleRightSpace() {
        // Verify Colon rule with test values for when flexible_right_spacing
        // is true.
        let nonTriggeringExamples = ColonRule.description.nonTriggeringExamples + #examples([
            "let abc:  Void\n",
            "let abc:  (Void, String, Int)\n",
            "let abc:  ([Void], String, Int)\n",
            "let abc:  [([Void], String, Int)]\n",
            "func abc(def:  Void) {}\n",
            "let abc = [Void:  Void]()\n",
        ])
        let triggeringExamples = #examples([
            "let abc↓:Void\n",
            "let abc↓ :Void\n",
            "let abc↓ : Void\n",
            "let abc↓ : [Void: Void]\n",
            "let abc↓ : (Void, String, Int)\n",
            "let abc↓ : ([Void], String, Int)\n",
            "let abc↓ : [([Void], String, Int)]\n",
            "let abc↓ :String=\"def\"\n",
            "let abc↓ :Int=0\n",
            "let abc↓ :Int = 0\n",
            "let abc↓:Int=0\n",
            "let abc↓:Int = 0\n",
            "let abc↓:Enum=Enum.Value\n",
            "func abc(def↓:Void) {}\n",
            "func abc(def↓ :Void) {}\n",
            "func abc(def↓ : Void) {}\n",
            "func abc(def: Void, ghi↓ :Void) {}\n",
            "let abc = [Void↓:Void]()\n",
            "let abc = [Void↓ : Void]()\n",
            "let abc = [Void↓ :  Void]()\n",
            "let abc = [1: [3↓ : 2], 3: 4]\n",
            "let abc = [1: [3↓ : 2], 3:  4]\n",
        ])
        let corrections = #corrections([
            "let abc↓:Void\n": "let abc: Void\n",
            "let abc↓ :Void\n": "let abc: Void\n",
            "let abc↓ : Void\n": "let abc: Void\n",
            "let abc↓ : [Void: Void]\n": "let abc: [Void: Void]\n",
            "let abc↓ : (Void, String, Int)\n": "let abc: (Void, String, Int)\n",
            "let abc↓ : ([Void], String, Int)\n": "let abc: ([Void], String, Int)\n",
            "let abc↓ : [([Void], String, Int)]\n": "let abc: [([Void], String, Int)]\n",
            "let abc↓ :String=\"def\"\n": "let abc: String=\"def\"\n",
            "let abc↓ :Int=0\n": "let abc: Int=0\n",
            "let abc↓ :Int = 0\n": "let abc: Int = 0\n",
            "let abc↓:Int=0\n": "let abc: Int=0\n",
            "let abc↓:Int = 0\n": "let abc: Int = 0\n",
            "let abc↓:Enum=Enum.Value\n": "let abc: Enum=Enum.Value\n",
            "func abc(def↓:Void) {}\n": "func abc(def: Void) {}\n",
            "func abc(def↓ :Void) {}\n": "func abc(def: Void) {}\n",
            "func abc(def↓ : Void) {}\n": "func abc(def: Void) {}\n",
            "func abc(def: Void, ghi↓ :Void) {}\n": "func abc(def: Void, ghi: Void) {}\n",
            "let abc = [Void↓:Void]()\n": "let abc = [Void: Void]()\n",
            "let abc = [Void↓ : Void]()\n": "let abc = [Void: Void]()\n",
            "let abc = [Void↓ :  Void]()\n": "let abc = [Void: Void]()\n",
            "let abc = [1: [3↓ : 2], 3: 4]\n": "let abc = [1: [3: 2], 3: 4]\n",
            "let abc = [1: [3↓ : 2], 3:  4]\n": "let abc = [1: [3: 2], 3:  4]\n",
        ])
        let description = ColonRule.description.with(triggeringExamples: triggeringExamples)
                                               .with(nonTriggeringExamples: nonTriggeringExamples)
                                               .with(corrections: corrections)

        verifyRule(description, ruleConfiguration: ["flexible_right_spacing": true])
    }

    @Test
    func colonWithoutApplyToDictionaries() {
        let nonTriggeringExamples = ColonRule.description.nonTriggeringExamples + #examples([
            "let abc = [Void:Void]()\n",
            "let abc = [Void : Void]()\n",
            "let abc = [Void:  Void]()\n",
            "let abc = [Void :  Void]()\n",
            "let abc = [1: [3 : 2], 3: 4]\n",
            "let abc = [1: [3 : 2], 3:  4]\n",
        ])
        let triggeringExamples = #examples([
            "let abc↓:Void\n",
            "let abc↓:  Void\n",
            "let abc↓ :Void\n",
            "let abc↓ : Void\n",
            "let abc↓ : [Void: Void]\n",
            "let abc↓ : (Void, String, Int)\n",
            "let abc↓ : ([Void], String, Int)\n",
            "let abc↓ : [([Void], String, Int)]\n",
            "let abc↓:  (Void, String, Int)\n",
            "let abc↓:  ([Void], String, Int)\n",
            "let abc↓:  [([Void], String, Int)]\n",
            "let abc↓ :String=\"def\"\n",
            "let abc↓ :Int=0\n",
            "let abc↓ :Int = 0\n",
            "let abc↓:Int=0\n",
            "let abc↓:Int = 0\n",
            "let abc↓:Enum=Enum.Value\n",
            "func abc(def↓:Void) {}\n",
            "func abc(def↓:  Void) {}\n",
            "func abc(def↓ :Void) {}\n",
            "func abc(def↓ : Void) {}\n",
            "func abc(def: Void, ghi↓ :Void) {}\n",
        ])
        let corrections = #corrections([
            "let abc↓:Void\n": "let abc: Void\n",
            "let abc↓:  Void\n": "let abc: Void\n",
            "let abc↓ :Void\n": "let abc: Void\n",
            "let abc↓ : Void\n": "let abc: Void\n",
            "let abc↓ : [Void: Void]\n": "let abc: [Void: Void]\n",
            "let abc↓ : (Void, String, Int)\n": "let abc: (Void, String, Int)\n",
            "let abc↓ : ([Void], String, Int)\n": "let abc: ([Void], String, Int)\n",
            "let abc↓ : [([Void], String, Int)]\n": "let abc: [([Void], String, Int)]\n",
            "let abc↓:  (Void, String, Int)\n": "let abc: (Void, String, Int)\n",
            "let abc↓:  ([Void], String, Int)\n": "let abc: ([Void], String, Int)\n",
            "let abc↓:  [([Void], String, Int)]\n": "let abc: [([Void], String, Int)]\n",
            "let abc↓ :String=\"def\"\n": "let abc: String=\"def\"\n",
            "let abc↓ :Int=0\n": "let abc: Int=0\n",
            "let abc↓ :Int = 0\n": "let abc: Int = 0\n",
            "let abc↓:Int=0\n": "let abc: Int=0\n",
            "let abc↓:Int = 0\n": "let abc: Int = 0\n",
            "let abc↓:Enum=Enum.Value\n": "let abc: Enum=Enum.Value\n",
            "func abc(def↓:Void) {}\n": "func abc(def: Void) {}\n",
            "func abc(def↓:  Void) {}\n": "func abc(def: Void) {}\n",
            "func abc(def↓ :Void) {}\n": "func abc(def: Void) {}\n",
            "func abc(def↓ : Void) {}\n": "func abc(def: Void) {}\n",
            "func abc(def: Void, ghi↓ :Void) {}\n": "func abc(def: Void, ghi: Void) {}\n",
        ])

        let description = ColonRule.description.with(triggeringExamples: triggeringExamples)
                                               .with(nonTriggeringExamples: nonTriggeringExamples)
                                               .with(corrections: corrections)

        verifyRule(description, ruleConfiguration: ["apply_to_dictionaries": false])
    }
    @Test(arguments: [false, true])
    func strictSwitchCaseSpacing(flexible: Bool) {
        let nonTriggering = #examples([
            "switch value { case .ready: run(); default: stop() }",
            "switch value { case .ready:  /* comment */ run(); default:\n stop() }",
            "switch value { case .ready: // comment\n run(); default:\r\n stop() }",
            "let value: Int = 0; let dict = [1: 2]",
            "switch value { case :  run() }",
            "switch value { case  : run(); default: stop() }",
            "switch value { case .ready // note: keep\n : run(); default: stop() }",
            #"let input = "switch value { case .ready // keep\r\n :  run(); default: stop() }""#,
        ])
        let triggering = #examples([
            "switch value { case .ready↓:  run(); default: stop() }",
            "switch value { case .ready: run(); default↓:stop() }",
            "switch value { case .ready↓:\trun(); default: stop() }",
            "switch value { case .one, .two where ready↓:  run(); default: stop() }",
            "switch value { case .ready↓:  run(); default↓:stop() }",
            "switch value { case .ready↓ :  run(); default: stop() }",
            "switch value { case .ready↓ : /* keep */ run(); default↓ :\r\n stop() }"
                .asExample(testWrappingInString: false),
            "switch value { case .ready // note: keep\n ↓:  run(); default: stop() }",
            "switch value { case .ready // keep\r\n ↓:  run(); default: stop() }"
                .asExample(testWrappingInString: false),
        ])
        let corrections = #corrections([
            "switch value { case .ready↓:  run(); default: stop() }":
                "switch value { case .ready: run(); default: stop() }",
            "switch value { case .ready: run(); default↓:stop() }":
                "switch value { case .ready: run(); default: stop() }",
            "switch value { case .ready↓:\trun(); default: stop() }":
                "switch value { case .ready: run(); default: stop() }",
            "switch value { case .one, .two where ready↓:  run(); default: stop() }":
                "switch value { case .one, .two where ready: run(); default: stop() }",
            "switch value { case .ready↓ :  run(); default: stop() }":
                "switch value { case .ready: run(); default: stop() }",
            "switch value { case .ready↓ : /* keep */ run(); default↓ :\r\n stop() }":
                "switch value { case .ready: /* keep */ run(); default:\r\n stop() }",
            "switch value { case .ready // note: keep\n ↓:  run(); default: stop() }":
                "switch value { case .ready // note: keep\n : run(); default: stop() }",
            "switch value { case .ready // keep\r\n ↓:  run(); default: stop() }":
                "switch value { case .ready // keep\r\n : run(); default: stop() }",
        ])
        let description = ColonRule.description.with(nonTriggeringExamples: nonTriggering)
            .with(triggeringExamples: triggering).with(corrections: corrections)
        verifyRule(description, ruleConfiguration: ["strict_switch_case_spacing": true,
                                                     "flexible_right_spacing": flexible])
    }

    @Test(arguments: [false, true])
    func defaultSwitchCaseSpacingAllowsAlignment(flexible: Bool) {
        let description = ColonRule.description.with(nonTriggeringExamples: #examples([
            "switch value { case .ready:  run(); default:  stop() }",
        ])).with(triggeringExamples: []).with(corrections: [:])
        verifyRule(description, ruleConfiguration: ["flexible_right_spacing": flexible])
    }

}
