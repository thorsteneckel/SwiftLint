@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ABCSizeRuleTests {
    @Test(arguments: [
        ("let first = a, second = b; total = first; total += second", "assignments: 4, calls: 0, conditions: 0"),
        ("service?.open()?.close(); body?()", "assignments: 0, calls: 3, conditions: 0"),
        ("guard ready && flag || backup, allowed else { return }", "assignments: 0, calls: 0, conditions: 4"),
        ("if let first, let second = value { return }", "assignments: 2, calls: 0, conditions: 2"),
        ("for item in items where ok { repeat {} while done }", "assignments: 0, calls: 0, conditions: 3"),
        ("switch n { case 0, 1: break; default: break }", "assignments: 0, calls: 0, conditions: 1"),
        ("do { try run() } catch { retry() }", "assignments: 0, calls: 2, conditions: 1"),
        ("let x = flag ? a + b : c == d", "assignments: 1, calls: 0, conditions: 1"),
        ("#if CHECK\nfirst()\n#else\nsecond()\n#endif", "assignments: 0, calls: 2, conditions: 0"),
    ])
    func reportsTheThreeComponents(statements: String, counts: String) throws {
        let rule = try ABCSizeRule(configuration: ["maximum_size": 0])
        let file = SwiftLintFile(contents: "func run() {\n\(statements)\n}")
        let result = rule.validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.reason.hasSuffix("(\(counts))") == true)
    }

    @Test
    func comparesTheMagnitudeWithTheConfiguredLimit() throws {
        let file = SwiftLintFile(contents: "func run() { let x = a(); let y = b(); var z = c(); d() }")
        let atLimit = try ABCSizeRule(configuration: ["maximum_size": 5])
        #expect(atLimit.validate(file: file).isEmpty)
        let below = try ABCSizeRule(configuration: ["maximum_size": 4, "severity": "error"])
        let violations = below.validate(file: file)
        #expect(violations.map(\.severity) == [.error])
        #expect(violations.first?.reason.contains("5.00") == true)
        #expect(throws: Issue.invalidConfiguration(ruleID: ABCSizeRule.identifier)) {
            try ABCSizeRule(configuration: ["maximum_size": -1])
        }
    }

    @Test
    func measuresNestedBodiesIndependentlyAndSkipsMacros() throws {
        let source = """
        func outer() {
            func inner() { a(); b() }
            struct Nested { init() { a(); b() } }
            work { a(); b() }
            #generated(a(), b())
        }
        """
        let rule = try ABCSizeRule(configuration: ["maximum_size": 1])
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.compactMap(\.location.line).sorted() == [2, 3, 4])
    }
}
