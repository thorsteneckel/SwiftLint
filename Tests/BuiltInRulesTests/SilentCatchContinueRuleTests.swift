@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftLintFramework
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SilentCatchContinueRuleTests {
    @Test(arguments: [
        "for item in items { do { try work(item) } catch { continue } }",
        "for x in xs { if ready { do { try work(x) } catch { continue } } }",
        "for x in xs { switch x { default: do { try work(x) } catch { continue } } }",
        "for x in xs { do { do { try work(x) } catch { continue } } catch {} }",
        "for x in xs { while ready { if ready { do { try work(x) } catch { continue } } } }",
        "for x in xs { do { try work(x) } catch Failure.expected {} catch { continue } }",
        "@MainActor func f() { for x in xs { do { try work(x) } catch { continue } } }",
        "for x in xs { let f = { for y in ys { do { try work(y) } catch { continue } } }; f() }",
        "while ready { do { try work() } catch { continue } }",
        "repeat { do { try work() } catch { continue } } while ready",
    ])
    func reportsAnUnpatternedCatchInALoopBody(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SilentCatchContinueRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "for item in items { do { try work(item) } catch { log(error); continue } }",
        "for item in items { do { try work(item) } catch SomeError.expected { continue } }",
        "for item in items { do { try work(item) } catch { /* expected */ continue } }",
        "for item in items { do { /* context */ try work(item) } catch { continue } }",
        "outer: for item in items { do { try work(item) } catch { continue outer } }",
        "for x in xs { do { try work(x) } catch Failure.expected where ready { continue } catch { log(error) } }",
        "for x in xs { let f = { do { try work(x) } catch { continue } }; f() }",
        "for x in xs { func inner() { do { try work(x) } catch { continue } } }",
        "for x in xs { struct S { func f() { do { try work(x) } catch { continue } } } }",
        "#example({ for x in xs { do { try work(x) } catch { continue } } })",
        "#if DEBUG\nfor x in xs { do { try work(x) } catch { continue } }\n#endif",
        "for x in xs { do {\n#if DEBUG\ntry work(x)\n#endif\n} catch { continue } }",
        "for x in xs { do { try #example(x) } catch { continue } }",
        "for item in items { do { try work(item) } catch { continue",
    ])
    func skipsExcludedCases(source: String) {
        #expect(SilentCatchContinueRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func skipsACommentAttachedToTheDoItemSemicolon() {
        let commented = SwiftLintFile(
            contents: "for x in xs { do { try work(x) } catch { continue }; // expected failure\n}"
        )
        let uncommented = SwiftLintFile(contents: "for x in xs { do { try work(x) } catch { continue };\n}")
        #expect(!commented.syntaxTree.hasError)
        #expect(!uncommented.syntaxTree.hasError)
        let rule = SilentCatchContinueRule()
        #expect(rule.validate(file: commented).isEmpty)
        #expect(rule.validate(file: uncommented).count == 1)
    }

    @Test
    func reportsOnlyUnpatternedCatchesAtTheirOwnPositions() {
        let source = """
        while ready {
            do { try work() } catch Failure.expected { continue } catch { continue }
            if ready { do { try work() } catch { continue } }
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = SilentCatchContinueRule().validate(file: file)
        #expect(result.compactMap(\.location.line).sorted() == [2, 3])
        #expect(result.first { $0.location.line == 2 }?.location.character == 59)
    }

    @Test(arguments: [
        "while ready { do { try work() } catch { continue } // swiftlint:disable:this silent_catch_continue\n}",
        "while ready { do { try work() }\n// swiftlint:disable:next silent_catch_continue\ncatch { continue }\n}",
    ])
    func attachedDisableCommandsSuppressTheFindingWithoutBeingSuperfluous(source: String) throws {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SilentCatchContinueRule().validate(file: file).count == 1)

        let config = try #require(makeConfig(nil, SilentCatchContinueRule.identifier))
        #expect(config.rules.contains { type(of: $0).identifier == "superfluous_disable_command" })
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func intentionalCommentStillMakesDisableCommandSuperfluous() throws {
        let source = """
        while ready { do { try work() } catch { /* intentional */ continue } // swiftlint:disable:this silent_catch_continue
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SilentCatchContinueRule().validate(file: file).isEmpty)
        let config = try #require(makeConfig(nil, SilentCatchContinueRule.identifier))
        let result = violations(Example(code: source), config: config)
        #expect(result.map(\.ruleIdentifier) == ["superfluous_disable_command"])
    }

    @Test(arguments: [
        "while ready { do { try work() } catch { continue } // ordinary explanation\n}",
        "while ready { do { try work() } catch { continue } // swiftlint:disable:unknown silent_catch_continue\n}",
        "while ready { do { try work() } catch { continue } /* swiftlint:disable:this silent_catch_continue */ }",
        "while ready { do { try work() } catch { continue } /// swiftlint:disable:this silent_catch_continue\n}",
    ])
    func ordinaryCommentsAndInvalidCommandsStayExempt(source: String) throws {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SilentCatchContinueRule().validate(file: file).isEmpty)
        let config = try #require(makeConfig(nil, SilentCatchContinueRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func unrelatedValidDirectiveDoesNotHideTheRawFinding() {
        let source = "while ready { do { try work() } catch { continue } // swiftlint:disable:this force_cast\n}"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SilentCatchContinueRule().validate(file: file).count == 1)
    }

    @Test
    func checksAnOuterDoWhoseBodyContainsAnotherDo() {
        let source = "for x in xs { do { do { try work(x) } catch { log(error) } } catch { continue } }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SilentCatchContinueRule().validate(file: file).count == 1)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func reportsTheCatchAfterUnicode(lineBreak: String) {
        let source = ["let emoji = \"😀\"", "for x in xs { do { try work(x) } catch { continue } }"]
            .joined(separator: lineBreak)
        let result = SilentCatchContinueRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        if lineBreak == "\n" {
            #expect(result.first?.location.line == 2)
        }
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try SilentCatchContinueRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "while ready { do { try work() } catch { continue } }")
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: SilentCatchContinueRule.identifier)) {
            try SilentCatchContinueRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        while a { do { try work() } catch { continue } }
        // swiftlint:disable silent_catch_continue
        while b { do { try work() } catch { continue } }
        // swiftlint:enable silent_catch_continue
        while c { do { try work() } catch { continue } }
        """
        let config = try #require(makeConfig(nil, SilentCatchContinueRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
