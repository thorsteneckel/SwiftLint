@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct LocalBindingCountRuleTests {
    @Test
    func thresholdsAndSeverities() throws {
        let rule = try LocalBindingCountRule(configuration: ["warning": 1, "error": 2])
        let cases: [(String, ViolationSeverity?)] = [
            ("func f() { let a = 1 }", nil),
            ("func f() { let a = 1, b = 2 }", .warning),
            ("func f() { let a = 1, b = 2, c = 3 }", .error),
        ]
        for (source, expected) in cases {
            let result = rule.validate(file: SwiftLintFile(contents: source))
            #expect(result.count == (expected == nil ? 0 : 1))
            #expect(result.first?.severity == expected)
        }
    }

    @Test
    func defaultThresholdBoundaries() {
        let rule = LocalBindingCountRule()
        let cases: [(Int, ViolationSeverity?)] = [
            (10, nil),
            (11, .warning),
            (15, .warning),
            (16, .error),
        ]
        for (count, expected) in cases {
            let declarations = (0..<count).map { "let value\($0) = \($0)" }.joined(separator: "; ")
            let file = SwiftLintFile(contents: "func f() { \(declarations) }")
            let result = rule.validate(file: file)
            #expect(result.count == (expected == nil ? 0 : 1))
            #expect(result.first?.severity == expected)
        }
    }

    @Test
    func countsNestedTupleNamesAndIgnoresWildcards() throws {
        let rule = try LocalBindingCountRule(configuration: ["warning": 2])
        let file = SwiftLintFile(contents: "func f() { let (a, (b, _, c)) = values }")
        let result = rule.validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.reason.contains("3 local binding names") == true)
    }

    @Test
    func ignoresParametersAndNonDeclarationBindings() throws {
        let rule = try LocalBindingCountRule(configuration: ["warning": 0])
        let source = """
        func f(_ argument: Int) {
            if let value = optional { print(value) }
            for item in values { print(item) }
            do { try work() } catch let error { print(error) }
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test
    func nestedFunctionsAreCheckedIndependently() throws {
        let rule = try LocalBindingCountRule(configuration: ["warning": 1])
        let source = """
        func outer() {
            let outerValue = 1
            func inner() { let first = 1; let second = 2 }
        }
        """
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 3)
    }

    @Test
    func closuresAndLocalTypesAreNotChargedToTheFunction() throws {
        let rule = try LocalBindingCountRule(configuration: ["warning": 1])
        let source = """
        func outer() {
            let work = { let first = 1; let second = 2 }
            struct Local { var a = 1; var b = 2 }
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test
    func conditionalBranchesAloneDoNotExceedTheLowerBound() throws {
        let rule = try LocalBindingCountRule(configuration: ["warning": 1])
        let source = """
        func f() {
        #if FIRST
            let a = 1
        #else
            let b = 2
        #endif
            let c = 3
        }
        """
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsOnlyUnconditionalNamesAsLowerBound() throws {
        let rule = try LocalBindingCountRule(configuration: ["warning": 1, "error": 2])
        let source = """
        func f() {
            let a = 1
            #if FIRST
            let hiddenA = 1
            #if SECOND
            let hiddenB = 2
            #endif
            #else
            let hiddenC = 3
            #endif
            let b = 2
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = rule.validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.severity == .warning)
        #expect(result.first?.reason.contains("at least 2 local binding names") == true)
    }

    @Test
    func lowerBoundCanExceedErrorThreshold() throws {
        let rule = try LocalBindingCountRule(configuration: ["warning": 1, "error": 2])
        let source = "func f() {\nlet a = 1; let b = 2; let c = 3\n#if FIRST\nlet d = 4\n#endif\n}"
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.severity == .error)
        #expect(result.first?.reason.contains("at least 3 local binding names") == true)
    }

    @Test
    func nestedConditionalDeclarationsDoNotCountAsUnconditional() throws {
        let rule = try LocalBindingCountRule(configuration: ["warning": 1])
        let source = """
        func f() {
            let a = 1
            #if FIRST
            let b = 2
            #if SECOND
            let c = 3
            #endif
            #else
            let d = 4
            let e = 5
            #endif
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test
    func malformedPatternStillSkipsFunctionWithConditionalCompilation() throws {
        let rule = try LocalBindingCountRule(configuration: ["warning": 1])
        let source = "func f() {\nlet a = 1; let b = 2; let .some(x) = value\n#if FIRST\nprint(a)\n#endif\n}"
        let file = SwiftLintFile(contents: source)
        #expect(file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test
    func directivesInNestedClosureDoNotSkipTheOuterFunction() throws {
        let rule = try LocalBindingCountRule(configuration: ["warning": 1])
        let source = """
        func f() {
            let work = {
            #if FIRST
                print(1)
            #endif
            }
            let value = 2
        }
        """
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.reason.contains("Function has 2 local binding names") == true)
    }

    @Test
    func malformedFunctionIsSkipped() throws {
        let rule = try LocalBindingCountRule(configuration: ["warning": 0])
        let file = SwiftLintFile(contents: "func f() { let a = ; let b = 2 }")
        #expect(file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test
    func malformedNestedScopeAlsoSkipsItsEnclosingFunction() throws {
        let rule = try LocalBindingCountRule(configuration: ["warning": 1])
        let file = SwiftLintFile(contents: "func f() { let a = 1; let b = 2; let work = { let broken = } }")
        #expect(file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test
    func doesNotCheckAFunctionInsideAMacroArgument() throws {
        let rule = try LocalBindingCountRule(configuration: ["warning": 1])
        let source = "#example({ func f() { let a = 1; let b = 2 } })"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test
    func malformedSignatureSkipsAnOtherwiseCompleteBody() throws {
        let rule = try LocalBindingCountRule(configuration: ["warning": 1])
        let file = SwiftLintFile(contents: "func f( { let a = 1; let b = 2 }")
        #expect(file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func first() { let a = 1; let b = 2 }
        // swiftlint:disable local_binding_count
        func disabled() { let a = 1; let b = 2 }
        // swiftlint:enable local_binding_count
        func last() { let a = 1; let b = 2 }
        """
        let config = try #require(makeConfig(["warning": 1], LocalBindingCountRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
