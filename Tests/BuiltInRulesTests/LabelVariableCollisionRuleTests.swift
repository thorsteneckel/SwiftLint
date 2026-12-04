import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct LabelVariableCollisionRuleTests {
    @Test
    func identifierSpellingAndJumpBoundaries() {
        let cases: [(String, Int)] = [
            ("func f(_ loop: Int) { `loop`: while true { break loop } }", 1),
            ("func f(_ café: Int) { cafe\u{301}: while true { break cafe\u{301} } }", 0),
            ("func f(_ café: Int) { cafe\u{301}: while true { break café } }", 0),
            ("func f(_ loop: Int) { loop: while true { func inner() { break loop } } }", 0),
            ("func f(_ loop: Int) { loop: while true { call { break loop } } }", 0),
            ("func f(_ loop: Int) { call { loop: while true { break loop } } }", 1),
            ("func f() { call { loop in loop: while true { break loop } } }", 1),
            ("func f() { guard let loop = value else { return }; loop: while true { break loop } }", 1),
            ("func f() { let x = 1; call { [loop = x] in loop: while true { break loop } } }", 1),
            ("func f() { loop: while true { if let loop = value { use(loop) }; break loop } }", 0),
            ("func f() { func loop() {}; loop: while true { break loop } }", 0),
        ]
        for (contents, expected) in cases {
            let rule = LabelVariableCollisionRule()
            #expect(rule.validate(file: SwiftLintFile(contents: contents)).count == expected, "\(contents)")
        }
    }

    @Test
    func conditionalLocalOutsideItsBranch() {
        let contents = """
            func f() {
                #if FIRST
                let other = 1
                #else
                let loop = 1
                #endif
                loop: while true { break loop }
            }
            """
        #expect(LabelVariableCollisionRule().validate(file: SwiftLintFile(contents: contents)).isEmpty)
    }

    @Test
    func disableDirectiveAppliesAtJump() throws {
        let source = """
            func f(_ loop: Int) {
                loop: while true {
                    // swiftlint:disable:next label_variable_collision
                    if stop { break loop }
                    continue loop
                }
            }
            """
        let config = try #require(makeConfig(nil, LabelVariableCollisionRule.identifier, skipDisableCommandTests: true))
        let found = violations(Example(code: source), config: config)
        #expect(found.compactMap(\.location.line) == [5])
    }
}
