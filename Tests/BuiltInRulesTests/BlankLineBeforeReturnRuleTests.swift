@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct BlankLineBeforeReturnRuleTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func reportsConsecutiveLinesAndAllowsBlankLine(newline: String) {
        let tight = ["func f() -> Int {", "    let n = 1", "    return n", "}"].joined(separator: newline)
        let separated = ["func f() -> Int {", "    let n = 1", "", "    return n", "}"].joined(separator: newline)
        let rule = BlankLineBeforeReturnRule()
        let result = rule.validate(file: SwiftLintFile(contents: tight))
        #expect(result.count == 1)
        if newline != "\r\n" {
            #expect(result.first?.location.line == 3)
        }
        #expect(rule.validate(file: SwiftLintFile(contents: separated)).isEmpty)
    }

    @Test(arguments: [
        "let n = 1 // explanation\n    return n",
        "let n = 1\n    // Explain the result.\n    return n",
        "let n = 1\n    /* explanation\n\n       continued */\n    return n",
        "let n = 1\n    // swiftlint:disable:next blank_line_before_return\n    return n",
        "let n = 1\n    // swift-format-ignore: NeverForceUnwrap\n    return n",
    ])
    func leavesCommentsAndDirectivesAlone(betweenBraces: String) {
        let source = "func f() -> Int {\n    \(betweenBraces)\n}"
        #expect(BlankLineBeforeReturnRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsSuperfluousDisableWhenCommentedGapIsSkipped() throws {
        let source = """
        func f() -> Int {
            let n = 1
            // swiftlint:disable:next blank_line_before_return
            return n
        }
        """
        let config = try #require(makeConfig(nil, BlankLineBeforeReturnRule.identifier))
        let result = violations(Example(code: source), config: config)
        #expect(result.map(\.ruleIdentifier) == ["superfluous_disable_command"])
    }

    @Test(arguments: [
        "func f() -> Int { return 1 }",
        "func f() -> Int { let n = 1; return n }",
        "func f() -> Int {\n#if DEBUG\n    let n = 1\n    return n\n#endif\n}",
        "func f() -> Int {\n#if DEBUG\n    work()\n#endif\n    return 1\n}",
        "func f() -> Int {\n    #warning(\"review\")\n    return 1\n}",
        "func f() -> Int {\n    #error(\"broken\")\n    return 1\n}",
        "let x = #example({\n    work()\n    return 1\n})",
        """
        func f(_ n: Int) -> Int {
            switch n {
            case 0:
                work()
                return 1
            default:
                return 2
            }
        }
        """,
        "func f() -> Int {\n    let n = 1\n    return n",
        "func f(_ n: Int?) -> Int {\n    guard let n else {\n        log()\n        return 0\n    }\n\n    return n\n}",
    ])
    func skipsExcludedContexts(source: String) {
        #expect(BlankLineBeforeReturnRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksClosureAndNestedBodyIndependently() {
        let source = """
        func f() -> Int {
            let closure = {
                work()
                return 1
            }
            return closure()
        }
        """
        let result = BlankLineBeforeReturnRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [4, 6])
    }

    @Test
    func checksNestedBlocksButNotDirectGuardElseReturns() {
        let source = """
        func f() -> Int {
            guard ready else {
                if condition {
                    log()
                    return 0
                }
                return 0
            }

            return 1
        }
        """
        let result = BlankLineBeforeReturnRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [5])
    }

    @Test(arguments: [
        "var value: Int {\n    work()\n    return 1\n}",
        "var value: Int {\n    get {\n        work()\n        return 1\n    }\n}",
    ])
    func checksImplicitAndExplicitGetters(source: String) {
        #expect(BlankLineBeforeReturnRule().validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test
    func severityCanBeConfigured() throws {
        let source = "func f() -> Int {\n    work()\n    return 1\n}"
        let file = SwiftLintFile(contents: source)
        let rule = try BlankLineBeforeReturnRule(configuration: ["severity": "error"])
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: BlankLineBeforeReturnRule.identifier)) {
            try BlankLineBeforeReturnRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func f() -> Int {
            work()
            return 1
        }
        // swiftlint:disable blank_line_before_return
        func g() -> Int {
            work()
            return 2
        }
        // swiftlint:enable blank_line_before_return
        func h() -> Int {
            work()
            return 3
        }
        """
        let config = try #require(makeConfig(nil, BlankLineBeforeReturnRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [3, 13])
    }
}
