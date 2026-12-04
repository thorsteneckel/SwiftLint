import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UnchangedWhileConditionRuleTests {
    @Test
    func checksLocalTypedSnapshotsAndNegatedFlagsWhenTheyCanEnter() throws {
        let config = try #require(makeConfig(["severity": "error"], "unchanged_while_condition"))
        let code = """
            typealias Flag = Bool
            func spin(_ active: Flag, done: Bool) {
                while active {}
                while !done { print("waiting", 3); continue }
                let snapshot = active
                while snapshot { continue }
                let no = false, yes = true, copy = no
                while copy {}
                while !yes {}
                while !no {}
            }
            """
        let findings = violations(Example(code: code), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [3, 4, 6, 10])
        #expect(findings.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesExternalStateExitsAndIndirectEffects() throws {
        let config = try #require(makeConfig(nil, "unchanged_while_condition"))
        let code = """
            var external = true
            func wait() {}
            func f(_ flag: Bool, changing: inout Bool) {
                while flag { wait() }
                while flag { if changing { return } }
                while flag { break }
                while changing { changing = false }
                while external {}
                var ready: Bool { external }
                while ready {}
                while flag, changing {}
            }
            """
        #expect(violations(Example(code: code), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func verifiesStandardPrintingAndNegation() throws {
        let config = try #require(makeConfig(nil, "unchanged_while_condition"))
        let code = """
            func print(_ x: Int) { if x == 0 { fatalError() } }
            extension Bool { static prefix func !(_ x: Bool) -> Bool { Bool.random() } }
            func f(_ flag: Bool) { while flag { print(0) }; while !flag {} }
            """
        #expect(violations(Example(code: code), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
