import SwiftLintFramework
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ScopedCommandRegionTests {
    private func lint(_ code: String, superfluous: Bool = false) throws -> [StyleViolation] {
        let config = try #require(makeConfig(nil, "colon", skipDisableCommandTests: !superfluous))
        return violations(Example(code: code), config: config)
    }

    @Test(arguments: [
        (
            """
            // swiftlint:disable colon
            // swiftlint:disable:this colon
            let first:String = ""
            // swiftlint:enable colon
            let second:String = ""
            """, [5]
        ),
        (
            """
            // swiftlint:disable colon
            // swiftlint:disable:next colon
            let first:String = ""
            let second:String = ""
            // swiftlint:enable colon
            let third:String = ""
            """, [6]
        ),
        (
            """
            // swiftlint:disable colon
            let first:String = ""
            // swiftlint:disable:previous colon
            let second:String = ""
            // swiftlint:enable colon
            let third:String = ""
            """, [6]
        ),
        (
            """
            // swiftlint:enable:this colon
            let first:String = ""
            """, [2]
        ),
        (
            """
            // swiftlint:enable:next colon
            let first:String = ""
            let second:String = ""
            """, [2, 3]
        ),
        (
            """
            let first:String = ""
            // swiftlint:enable:previous colon
            let second:String = ""
            """, [1, 3]
        ),
        (
            """
            // swiftlint:disable colon
            // swiftlint:enable:next colon
            let first:String = ""
            let second:String = ""
            // swiftlint:enable colon
            let third:String = ""
            """, [3, 6]
        ),
        (
            """
            // swiftlint:disable colon
            let first:String = ""
            // swiftlint:enable colon
            let second:String = ""
            """, [4]
        ),
    ])
    func scopedCommandsRestorePriorState(code: String, expectedLines: [Int]) throws {
        let result = try lint(code)
        #expect(result.allSatisfy { $0.ruleIdentifier == "colon" })
        #expect(result.compactMap(\.location.line).sorted() == expectedLines)
    }

    @Test(arguments: [
        (
            """
            // swiftlint:disable:next colon
            let first:String = ""
            // swiftlint:enable:previous colon
            let second:String = ""
            """, [2, 4]
        ),
        (
            """
            // swiftlint:enable:next colon
            let first:String = ""
            // swiftlint:disable:previous colon
            let second:String = ""
            """, [4]
        ),
    ])
    func laterScopedCommandWins(code: String, expectedLines: [Int]) throws {
        #expect(try lint(code).compactMap(\.location.line).sorted() == expectedLines)
    }

    @Test
    func scopedEnableAllDoesNotOverrideExplicitRuleDisable() throws {
        let code = """
            // swiftlint:disable all
            // swiftlint:disable colon
            let first:String = "" // swiftlint:enable:this all
            // swiftlint:enable all
            let second:String = ""
            // swiftlint:enable colon
            let third:String = ""
            """
        #expect(try lint(code).compactMap(\.location.line) == [7])
    }

    @Test
    func scopedEnableAllOnlyEnablesItsLine() throws {
        let code = """
            // swiftlint:disable all
            let first:String = "" // swiftlint:enable:this all
            let second:String = ""
            // swiftlint:enable all
            let third:String = ""
            """
        #expect(try lint(code).compactMap(\.location.line).sorted() == [2, 5])
    }

    @Test
    func unscopedCommandOnTargetLineUpdatesStateAfterOverlay() throws {
        let code = """
            // swiftlint:disable:next colon
            // swiftlint:disable colon
            let first:String = ""
            // swiftlint:enable colon
            let second:String = ""
            """
        #expect(try lint(code).compactMap(\.location.line) == [5])
    }

    @Test
    func correctionRespectsScopedEnableAndPersistentDisableAtEOF() throws {
        let code = """
            // swiftlint:disable colon
            let before:String = ""
            // swiftlint:enable:next colon
            let visible:String = ""
            let after:String = ""
            // swiftlint:enable colon
            let last:String = ""
            """
        let expected = """
            // swiftlint:disable colon
            let before:String = ""
            // swiftlint:enable:next colon
            let visible: String = ""
            let after:String = ""
            // swiftlint:enable colon
            let last: String = ""
            """
        let config = try #require(makeConfig(nil, "colon", skipDisableCommandTests: true))
        let file = SwiftLintFile(contents: code)
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: config).collect(into: storage)
        #expect(linter.correct(using: storage)["colon"] == 2)
        #expect(file.contents == expected)
    }

    @Test(arguments: ["\n", "\r\n"])
    func syntaxRewriterRespectsScopedEnableAndPersistentDisableAtEOF(newline: String) throws {
        let code = """
            // swiftlint:disable redundant_void_return
            func before() -> Void {}
            // swiftlint:enable:next redundant_void_return
            func visible() -> Void {}
            func after() -> Void {}
            // swiftlint:enable redundant_void_return
            func last() -> Void {}
            """
        let expected = """
            // swiftlint:disable redundant_void_return
            func before() -> Void {}
            // swiftlint:enable:next redundant_void_return
            func visible() {}
            func after() -> Void {}
            // swiftlint:enable redundant_void_return
            func last() {}
            """
        let config = try #require(makeConfig(nil, "redundant_void_return", skipDisableCommandTests: true))
        let file = SwiftLintFile(contents: code.split(separator: "\n", omittingEmptySubsequences: false)
            .joined(separator: newline))
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: config).collect(into: storage)
        let corrections = linter.correct(using: storage)
        let expectedOutput = expected.split(separator: "\n", omittingEmptySubsequences: false)
            .joined(separator: newline)
        #expect(corrections["redundant_void_return"] == 2)
        #expect(file.contents == expectedOutput)
        let secondStorage = RuleStorage()
        let secondLinter = Linter(file: file, configuration: config).collect(into: secondStorage)
        #expect(secondLinter.correct(using: secondStorage)["redundant_void_return"] == nil)
        #expect(file.contents == expectedOutput)
    }

    @Test
    func syntaxRewriterRespectsScopedEnableAfterEnabledFirstNode() throws {
        let code = """
            func control() -> Void {}
            // swiftlint:disable redundant_void_return
            func before() -> Void {}
            // swiftlint:enable:next redundant_void_return
            func visible() -> Void {}
            func after() -> Void {}
            // swiftlint:enable redundant_void_return
            func last() -> Void {}
            """
        let expected = """
            func control() {}
            // swiftlint:disable redundant_void_return
            func before() -> Void {}
            // swiftlint:enable:next redundant_void_return
            func visible() {}
            func after() -> Void {}
            // swiftlint:enable redundant_void_return
            func last() {}
            """
        let config = try #require(makeConfig(nil, "redundant_void_return", skipDisableCommandTests: true))
        let file = SwiftLintFile(contents: code)
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: config).collect(into: storage)
        #expect(linter.correct(using: storage)["redundant_void_return"] == 3)
        #expect(file.contents == expected)
    }

    @Test(arguments: ["\n", "\r\n"])
    func redundantVoidReturnPreservesDisabledClauseAndComments(newline: String) throws {
        let source = [
            "@available(*, deprecated)",
            "func protected()",
            "    // swiftlint:disable:next redundant_void_return",
            "    -> Void {}",
            "func commented() -> /* keep */ Void {}",
            "func active() -> Void {}",
        ].joined(separator: newline)
        let expected = [
            "@available(*, deprecated)",
            "func protected()",
            "    // swiftlint:disable:next redundant_void_return",
            "    -> Void {}",
            "func commented() -> /* keep */ Void {}",
            "func active() {}",
        ].joined(separator: newline)
        let config = try #require(makeConfig(nil, "redundant_void_return", skipDisableCommandTests: true))
        let file = SwiftLintFile(contents: source)
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: config).collect(into: storage)
        #expect(linter.correct(using: storage)["redundant_void_return"] == 1)
        #expect(file.contents == expected)
        let secondStorage = RuleStorage()
        let secondLinter = Linter(file: file, configuration: config).collect(into: secondStorage)
        #expect(secondLinter.correct(using: secondStorage)["redundant_void_return"] == nil)
        #expect(file.contents == expected)
    }

    @Test
    func redundantVoidReturnLeavesDisabledNestedFunctionsAndCorrectsLaterSibling() throws {
        let source = """
            // swiftlint:disable redundant_void_return
            func outer() -> Void {
                func nested() -> Void {}
            }
            // swiftlint:enable redundant_void_return
            func active() -> Void {}
            """
        let expected = """
            // swiftlint:disable redundant_void_return
            func outer() -> Void {
                func nested() -> Void {}
            }
            // swiftlint:enable redundant_void_return
            func active() {}
            """
        let config = try #require(makeConfig(nil, "redundant_void_return", skipDisableCommandTests: true))
        let file = SwiftLintFile(contents: source)
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: config).collect(into: storage)
        #expect(linter.correct(using: storage)["redundant_void_return"] == 1)
        #expect(file.contents == expected)
    }

    @Test(arguments: ["\n", "\r\n"])
    func redundantVoidReturnCorrectsOutsideFileScopedDirectives(newline: String) throws {
        let directive = "redundant_void_return"
        let cases = [
            (["// swiftlint:disable:previous \(directive)", "func active() -> Void {}"],
             ["// swiftlint:disable:previous \(directive)", "func active() {}"]),
            (["func active() -> Void {}", "// swiftlint:disable:next \(directive)"],
             ["func active() {}", "// swiftlint:disable:next \(directive)"]),
        ]
        let config = try #require(makeConfig(nil, directive, skipDisableCommandTests: true))
        for (source, expected) in cases {
            let file = SwiftLintFile(contents: source.joined(separator: newline))
            let storage = RuleStorage()
            let linter = Linter(file: file, configuration: config).collect(into: storage)
            #expect(linter.correct(using: storage)[directive] == 1)
            #expect(file.contents == expected.joined(separator: newline))
        }
    }

    @Test
    func restrictedRegionsKeepOtherIdentifiersInMatchingCommands() throws {
        let file = SwiftLintFile(contents: """
            // swiftlint:disable colon force_cast
            // swiftlint:enable:this colon
            let first:String = ""
            """)
        let regions = file.regions(restrictingRuleIdentifiers: ["colon"])
        let line = Location(file: file.path, line: 2, character: 1)
        let region = try #require(regions.first { $0.contains(line) })
        #expect(!region.disabledRuleIdentifiers.contains("colon"))
        #expect(region.disabledRuleIdentifiers.contains("force_cast"))
    }
}
