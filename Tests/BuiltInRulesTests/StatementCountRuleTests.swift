@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct StatementCountRuleTests {
    @Test
    func thresholdsAndSeverities() throws {
        let rule = try StatementCountRule(configuration: ["warning": 2, "error": 3])
        let cases: [(String, ViolationSeverity?)] = [
            ("func f() { a(); b() }", nil),
            ("func f() { a(); b(); c() }", .warning),
            ("func f() { a(); b(); c(); d() }", .error),
        ]
        for (contents, expected) in cases {
            let violations = rule.validate(file: SwiftLintFile(contents: contents))
            #expect(violations.count == (expected == nil ? 0 : 1))
            #expect(violations.first?.severity == expected)
        }
    }

    @Test
    func disableAndEnableCommandsControlConfiguredThreshold() throws {
        let source = """
        func first() { a(); b() }
        // swiftlint:disable statement_count
        func ignored() { a(); b() }
        // swiftlint:enable statement_count
        func enabledAgain() { a(); b() }
        """
        let configuration = try #require(makeConfig(["warning": 1], StatementCountRule.identifier,
                                                    skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: configuration)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test
    func mutuallyExclusiveBranchesUseTheLargestAlternative() throws {
        let rule = try StatementCountRule(configuration: ["warning": 2])
        let source = """
        func f() {
        #if FIRST
            a()
            b()
        #else
            c()
        #endif
            d()
        }
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.severity == .warning)
        #expect(violations.first?.reason.contains("2...3 possible statements") == true)
    }

    @Test
    func missingElseIncludesAnEmptyAlternativeForSeverity() throws {
        let rule = try StatementCountRule(configuration: ["warning": 2, "error": 3])
        let source = """
        func f() {
        #if FIRST
            a()
            b()
            c()
        #endif
            d()
        }
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.severity == .error)
        #expect(violations.first?.reason.contains("1...4 possible statements") == true)
    }

    @Test
    func separateDirectivesUseConservativeBoundsWithoutResolvingFlags() throws {
        let rule = try StatementCountRule(configuration: ["warning": 1])
        let source = """
        func f() {
        #if FIRST
            a()
        #endif
        #if !FIRST
            b()
        #endif
        }
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.reason.contains("0...2 possible statements") == true)
    }

    @Test
    func conditionalSwitchCasesAreAlternatives() throws {
        let rule = try StatementCountRule(configuration: ["warning": 3])
        let source = """
        func f(_ value: Int) {
            switch value {
            #if FIRST
            case 1: a(); b()
            #else
            case 2: c()
            #endif
            default: d()
            }
        }
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.reason.contains("3...4 possible statements") == true)
    }

    @Test
    func nestedCallablesAreCheckedWithoutChargingTheirBodiesToTheParent() throws {
        let rule = try StatementCountRule(configuration: ["warning": 3])
        let source = """
        func outer() {
            func nested() { a(); b(); c(); d() }
            let closure = { a(); b(); c(); d() }
            var value: Int { a(); b(); c(); return 1 }
            struct Local { func method() { a(); b(); c(); d() } }
            print(0)
        }
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 4)
        #expect(violations.compactMap(\.location.line).sorted() == [2, 3, 4, 5])
        #expect(violations.allSatisfy { $0.reason.contains("4 statements") })
    }

    @Test(arguments: [
        "func f() { a(); b(); c()",
        "let closure = { a(); b(); c()",
        "var value: Int { a(); b(); return 1",
    ])
    func callableBodiesWithSyntaxErrorsAreSkipped(contents: String) throws {
        let rule = try StatementCountRule(configuration: ["warning": 1])
        #expect(rule.validate(file: SwiftLintFile(contents: contents)).isEmpty)
    }
}
