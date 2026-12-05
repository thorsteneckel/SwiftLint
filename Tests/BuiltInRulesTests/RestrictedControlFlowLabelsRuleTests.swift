import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct RestrictedControlFlowLabelsRuleTests {
    @Test
    func allowedTargets() throws {
        let contents = """
            one: for x in xs { break one }
            two: while true { break two }
            three: repeat { break three } while run()
            four: switch value { default: break four }
            five: if ready { break five }
            six: do { break six }
            """
        let cases: [(Bool, Bool, [Int])] = [
            (false, false, [1, 2, 3, 4, 5, 6]),
            (true, false, [4, 5, 6]),
            (false, true, [1, 2, 3, 5, 6]),
            (true, true, [5, 6]),
        ]
        for (loops, switches, lines) in cases {
            let rule = try RestrictedControlFlowLabelsRule(configuration: [
                "allow_loop_labels": loops,
                "allow_switch_labels": switches,
            ])
            let found = rule.validate(file: SwiftLintFile(contents: contents))
            #expect(found.compactMap(\.location.line).sorted() == lines)
        }
    }
}
