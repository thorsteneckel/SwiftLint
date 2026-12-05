import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct ReassignedCatchBindingRuleTests {
    @Test
    func lexicalBindingAndTargets() {
        let cases: [(String, Int)] = [
            ("catch var e { let f = { e = normalized }; f() }", 1),
            ("catch var e { let f = { e in e = normalized }; f(e) }", 0),
            ("catch var e { consume { [e] in use(e) } }", 0),
            ("catch var e { e[0] = replacement }", 0),
            ("catch var e { (count, (e, other)) = values }", 1),
            ("catch var e { do { try other() } catch var other { e = normalized } }", 1),
            ("catch var `repeat` { `repeat` = replacement }", 1),
            ("catch var café { var cafe\u{301} = other; cafe\u{301} = replacement }", 0),
            ("catch var e {\n#if OVERRIDE\nvar e = other\n#endif\ne = replacement\n}", 0),
        ]
        for (contents, expected) in cases {
            let rule = ReassignedCatchBindingRule()
            let file = SwiftLintFile(contents: "do { try work() } " + contents)
            #expect(rule.validate(file: file).count == expected, "\(contents)")
        }
    }
}
