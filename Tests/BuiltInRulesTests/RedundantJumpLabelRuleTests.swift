import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct RedundantJumpLabelRuleTests {
    @Test
    func jumpTargets() {
        let cases: [(String, Int)] = [
            ("outer: for x in xs { inner: for y in ys { break outer; continue inner } }", 1),
            ("outer: while true { inner: switch x { default: break inner; continue outer } }", 2),
            ("outer: while true { inner: if yes { break inner } }", 0),
            ("outer: while true { run { break outer } }", 0),
            ("outer: while true { func f() { continue outer } }", 0),
            ("outer: while true { defer { break outer } }", 0),
            ("café: while true { break cafe\u{301} }", 0),
            ("`repeat`: while true { break `repeat` }", 1),
            ("outer: while true { break `outer` }", 1),
        ]
        for (contents, expected) in cases {
            let rule = RedundantJumpLabelRule()
            #expect(rule.validate(file: SwiftLintFile(contents: contents)).count == expected, "\(contents)")
        }
    }

    @Test
    func directiveAppliesToIndividualJumps() throws {
        let source = """
            outer: while run() {
                // swiftlint:disable:next redundant_jump_label
                if stop { break outer }
                continue outer
            }
            """
        let config = try #require(makeConfig(nil, RedundantJumpLabelRule.identifier, skipDisableCommandTests: true))
        let found = violations(Example(code: source), config: config)
        #expect(found.compactMap(\.location.line) == [4])
    }
}
