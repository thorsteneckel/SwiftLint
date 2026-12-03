@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct NestedCallClosureDepthRuleTests {
    @Test
    func thresholdsAndSeverities() throws {
        let rule = try NestedCallClosureDepthRule(configuration: ["warning": 1, "error": 2])
        let source = "outer { inner { deepest { work() } } }"
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 2)
        #expect(violations.map(\.severity) == [.warning, .error])
        #expect(violations.map(\.reason).contains { $0.contains("depth is 2") })
        #expect(violations.map(\.reason).contains { $0.contains("depth is 3") })
    }

    @Test
    func defaultThresholdBoundaries() {
        let rule = NestedCallClosureDepthRule()
        let cases: [(String, [ViolationSeverity])] = [
            ("a { b { c { work() } } }", []),
            ("a { b { c { d { work() } } } }", [.warning]),
            ("a { b { c { d { e { work() } } } } }", [.warning, .warning]),
            ("a { b { c { d { e { f { work() } } } } } }", [.warning, .warning, .error]),
        ]
        for (contents, expected) in cases {
            let violations = rule.validate(file: SwiftLintFile(contents: contents))
            #expect(violations.map(\.severity) == expected)
        }
    }

    @Test(arguments: [
        "outer { inner { work() } }",
        "outer({ inner({ work() }) })",
        "outer { work() } completion: { inner { work() } }",
        "[1, 2].map { value in [value].map { $0 + 1 } }",
        "VStack { HStack { Text(\"hello\") } }",
    ])
    func checksDirectClosuresIncludingSynchronousAndBuilderSyntax(source: String) throws {
        let rule = try NestedCallClosureDepthRule(configuration: ["warning": 1])
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).count == 1)
    }

    @Test(arguments: [
        "outer({ work() }, completion: { finish() })",
        "outer { func local() { inner { work() } }; local() }",
        "outer { let action = { inner { work() } }; action() }",
        "outer { struct Local { func f() { inner { work() } } } }",
        "outer { let value: Int { inner { work() }; return 0 } }",
        "outer(({ inner { work() } }))",
    ])
    func siblingsAndIndependentScopesDoNotIncreaseDepth(source: String) throws {
        let rule = try NestedCallClosureDepthRule(configuration: ["warning": 1])
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test
    func macrosAreNotCallClosuresButNestedCallsAreChecked() throws {
        let rule = try NestedCallClosureDepthRule(configuration: ["warning": 1])
        let source = "#example { outer { inner { work() } } }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).count == 1)
    }

    @Test
    func conditionalCompilationBranchesAreInspected() throws {
        let rule = try NestedCallClosureDepthRule(configuration: ["warning": 1])
        let source = "outer {\n#if FIRST\nfirst { work() }\n#else\nsecond { work() }\n#endif\n}"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).count == 2)
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() throws {
        let rule = try NestedCallClosureDepthRule(configuration: ["warning": 1])
        let source = "// header\r\nlet emoji = \"😀\"; outer { inner { work() } }\r\n"
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 2)
        #expect(violations.first?.location.character == 33)
    }

    @Test
    func malformedAncestorStopsDepthCounting() throws {
        let rule = try NestedCallClosureDepthRule(configuration: ["warning": 1])
        let source = "outer { let broken = ; middle { inner { work() } } }"
        let file = SwiftLintFile(contents: source)
        #expect(file.syntaxTree.hasError)
        let violations = rule.validate(file: file)
        #expect(violations.count == 1)
        #expect(violations.first?.reason.contains("depth is 2") == true)
    }

    @Test
    func malformedClosureIsSkipped() throws {
        let rule = try NestedCallClosureDepthRule(configuration: ["warning": 1])
        let file = SwiftLintFile(contents: "outer { inner { let value = } }")
        #expect(file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }
}
