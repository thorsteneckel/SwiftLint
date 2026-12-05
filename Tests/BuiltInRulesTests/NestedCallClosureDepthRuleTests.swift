@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftLintFramework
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

    @Test
    func configuredBoundaryRestartsDepthAndStillVisitsInnerClosures() throws {
        let rule = try NestedCallClosureDepthRule(configuration: ["warning": 1, "context_boundary_calls": ["map"]])
        let source = "outer { values.map { a { b { work() } } } }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = rule.validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.reason.contains("depth is 2") == true)
        #expect(result.first?.location.character == 28)
    }

    @Test(arguments: [
        "outer { map({ a { b {} } }) }",
        "outer { map { a { b {} } } }",
        "outer { map { work() } completion: { a { b {} } } }",
        "outer { value.map { a { b {} } } }",
        "outer { map { a { map { b { c {} } } } } }",
    ])
    func boundaryCoversAllDirectClosureForms(source: String) throws {
        let rule = try NestedCallClosureDepthRule(configuration: ["warning": 1, "context_boundary_calls": ["map"]])
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = rule.validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.reason.contains("depth is 2") == true)
    }

    @Test
    func exactNamesAreSyntacticAndUnselectedCallsStillCount() throws {
        let source = "outer { Map { work() }; custom.map { a { b {} } }; other { work() } }"
        let rule = try NestedCallClosureDepthRule(configuration: ["warning": 1, "context_boundary_calls": ["map"]])
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 3)
        #expect(result.allSatisfy { $0.reason.contains("depth is 2") })
    }

    @Test
    func emptyDefaultRetainsOldBehavior() throws {
        let rule = try NestedCallClosureDepthRule(configuration: ["warning": 1])
        #expect(rule.validate(file: SwiftLintFile(contents: "outer { values.map { work() } }")).count == 1)
    }

    @Test
    func severityConfigurationFormsRemainCompatible() throws {
        let source = "a { b { c {} } }"
        let configurations: [Any] = [[1, 2], ["warning": 1, "error": 2]]
        for configuration in configurations {
            let rule = try NestedCallClosureDepthRule(configuration: configuration)
            let result = rule.validate(file: SwiftLintFile(contents: source))
            #expect(result.map(\.severity) == [.warning, .error])
        }
        let warningOnly = try NestedCallClosureDepthRule(configuration: ["warning": 1])
        #expect(warningOnly.configuration.severityConfiguration.error == nil)
        let oneThreshold = try NestedCallClosureDepthRule(configuration: [1])
        #expect(oneThreshold.configuration.severityConfiguration.error == nil)
        let explicitNil = try NestedCallClosureDepthRule(configuration: ["error": nil] as [String: Any?])
        #expect(explicitNil.configuration.severityConfiguration.error == nil)
        let singleInteger = try NestedCallClosureDepthRule(configuration: 1)
        #expect(singleInteger.configuration.severityConfiguration.warning == 1)
        #expect(singleInteger.configuration.severityConfiguration.error == nil)
        let threeThresholds = try NestedCallClosureDepthRule(configuration: [1, 2, 9])
        #expect(threeThresholds.configuration.severityConfiguration.error == 2)
        let errorOnly = try NestedCallClosureDepthRule(configuration: ["error": 8])
        #expect(errorOnly.configuration.severityConfiguration.warning == 3)
        #expect(errorOnly.configuration.severityConfiguration.error == 8)
        let unknown = try NestedCallClosureDepthRule(configuration: ["other": true])
        #expect(unknown.configuration.severityConfiguration.warning == 3)
        #expect(unknown.configuration.severityConfiguration.error == 5)
    }

    @Test
    func contextOnlyAndRepeatedConfigurationPreserveSeverityBehavior() throws {
        var configuration = NestedCallClosureDepthConfiguration()
        try configuration.apply(configuration: ["context_boundary_calls": "map"])
        #expect(configuration.contextBoundaryCalls == ["map"])
        #expect(configuration.severityConfiguration.warning == 3)
        #expect(configuration.severityConfiguration.error == 5)

        try configuration.apply(configuration: ["warning": 1])
        #expect(configuration.contextBoundaryCalls == ["map"])
        #expect(configuration.severityConfiguration.warning == 1)
        #expect(configuration.severityConfiguration.error == nil)

        try configuration.apply(configuration: [2, 4])
        #expect(configuration.contextBoundaryCalls == ["map"])
        #expect(configuration.severityConfiguration.warning == 2)
        #expect(configuration.severityConfiguration.error == 4)

        try configuration.apply(configuration: [:] as [String: Any])
        #expect(configuration.contextBoundaryCalls == ["map"])
        #expect(configuration.severityConfiguration.warning == 2)
        #expect(configuration.severityConfiguration.error == 4)
    }

    @Test
    func invalidConfigurationRemainsRejected() {
        let id = NestedCallClosureDepthRule.identifier
        #expect(throws: Issue.nothingApplied(ruleID: id)) {
            try NestedCallClosureDepthRule(configuration: [Int]())
        }
        #expect(throws: Issue.nothingApplied(ruleID: id)) {
            try NestedCallClosureDepthRule(configuration: "invalid")
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: id)) {
            try NestedCallClosureDepthRule(configuration: ["warning": "invalid"])
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: id)) {
            try NestedCallClosureDepthRule(configuration: ["context_boundary_calls": [42]])
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: id)) {
            try NestedCallClosureDepthRule(configuration: ["error": "invalid"])
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: id)) {
            try NestedCallClosureDepthRule(configuration: ["context_boundary_calls": nil] as [String: Any?])
        }
    }

    @Test
    func boundaryDoesNotSuppressSwiftLintDirectives() throws {
        let source = """
        map {
            // swiftlint:disable:next nested_call_closure_depth
            a { b {} }
        }
        """
        let config = try #require(makeConfig(["warning": 1, "context_boundary_calls": ["map"]],
                                             NestedCallClosureDepthRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }
}
