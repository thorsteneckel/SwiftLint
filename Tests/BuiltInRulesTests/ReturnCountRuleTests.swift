@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ReturnCountRuleTests {
    @Test
    func thresholdsAndSeverities() throws {
        let rule = try ReturnCountRule(configuration: ["warning": 1, "error": 2])
        let cases: [(String, ViolationSeverity?)] = [
            ("func f() { return }", nil),
            ("func f() { if flag { return }; return }", .warning),
            ("func f() { if a { return }; if b { return }; return }", .error),
        ]
        for (contents, expected) in cases {
            let violations = rule.validate(file: SwiftLintFile(contents: contents))
            #expect(violations.count == (expected == nil ? 0 : 1))
            #expect(violations.first?.severity == expected)
        }
    }

    @Test
    func guardElseCountsOnlyReturnsWithTheSameCallableScope() throws {
        let rule = try ReturnCountRule(configuration: ["warning": 1])
        let source = """
        func f() -> Int {
            guard flag else {
                let nested = { () -> Int in return 3 }
                if other { return 1 }
                return 2
            }
            return 0
        }
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.reason.contains("3 explicit returns (2 in guard else)") == true)
    }

    @Test
    func localCallablesAndImplicitGettersAreIndependent() throws {
        let rule = try ReturnCountRule(configuration: ["warning": 1])
        let source = """
        func f() -> Int {
            func nested() -> Int { if flag { return 1 }; return 2 }
            var value: Int { if flag { return 3 }; return 4 }
            let closure = { () -> Int in if flag { return 5 }; return 6 }
            return 0
        }
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 3)
        #expect(violations.allSatisfy { $0.reason.contains("2 explicit returns (0 in guard else)") })
    }

    @Test
    func mutuallyExclusiveBranchesAreNotAddedTogether() throws {
        let rule = try ReturnCountRule(configuration: ["warning": 1])
        let source = """
        func f() -> Int {
        #if DEBUG
            return 1
        #else
            return 2
        #endif
        }
        """
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func missingElseIncludesAnEmptyPathAndPossibleThresholdSeverity() throws {
        let rule = try ReturnCountRule(configuration: ["warning": 1, "error": 2])
        let source = """
        func f() -> Int {
        #if DEBUG
            if first { return 1 }
            if second { return 2 }
            return 3
        #endif
        }
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.severity == .error)
        #expect(violations.first?.reason.contains("0...3 possible explicit returns") == true)
    }

    @Test
    func nestedAndElseIfAlternativesProduceBounds() throws {
        let rule = try ReturnCountRule(configuration: ["warning": 2])
        let source = """
        func f() -> Int {
        #if FIRST
            return 1
        #elseif SECOND
            if condition { return 2 }
            return 3
        #else
            #if THIRD
                if condition { return 4 }
                if other { return 5 }
                return 6
            #endif
        #endif
            return 0
        }
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.reason.contains("1...4 possible explicit returns") == true)
    }

    @Test
    func conditionalSwitchCasesAreAlternatives() throws {
        let rule = try ReturnCountRule(configuration: ["warning": 2])
        let source = """
        func f(_ value: Int) -> Int {
            switch value {
            #if FIRST
            case 1: return 1
            case 2: return 2
            #else
            case 3: return 3
            #endif
            default: return 0
            }
        }
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.reason.contains("2...3 possible explicit returns") == true)
    }

    @Test
    func guardAndTotalBoundsAreReportedIndependently() throws {
        let rule = try ReturnCountRule(configuration: ["warning": 1])
        let source = """
        func f() -> Int {
        #if FIRST
            guard flag else { return 0 }
            return 1
        #else
            if first { return 2 }
            if second { return 3 }
            return 4
        #endif
        }
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.reason.contains("2...3 possible explicit returns") == true)
        #expect(violations.first?.reason.contains("0...1 in guard else (independently bounded ranges)") == true)
    }

    @Test
    func separateDirectivesRemainConservativeWithoutBuildFlags() throws {
        let rule = try ReturnCountRule(configuration: ["warning": 1])
        let source = """
        func f() -> Int {
        #if FIRST
            return 1
        #endif
        #if !FIRST
            return 2
        #endif
        }
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.reason.contains("0...2 possible explicit returns") == true)
    }

    @Test
    func nestedCallablesInBranchesKeepTheirOwnCounts() throws {
        let rule = try ReturnCountRule(configuration: ["warning": 1])
        let source = """
        func outer() -> Int {
        #if FIRST
            let closure = { () -> Int in if flag { return 1 }; return 2 }
            return 3
        #else
            func inner() -> Int { if flag { return 4 }; return 5 }
            return 6
        #endif
        }
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 2)
        #expect(violations.allSatisfy { $0.reason.contains("2 explicit returns (0 in guard else)") })
    }

    @Test
    func callablesUnderConditionalCompilationAreCheckedIndividually() throws {
        let rule = try ReturnCountRule(configuration: ["warning": 1])
        let source = """
        #if FIRST
        func first() -> Int { if flag { return 1 }; return 2 }
        #else
        func second() -> Int { return 3 }
        #endif
        """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.reason.contains("2 explicit returns (0 in guard else)") == true)
    }

    @Test(arguments: [
        "let f = { if flag { return 1 }; return 2",
        "var value: Int { if flag { return 1 }; return 2",
    ])
    func bodiesMissingAClosingBraceAreSkipped(source: String) throws {
        let rule = try ReturnCountRule(configuration: ["warning": 1])
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }
}
