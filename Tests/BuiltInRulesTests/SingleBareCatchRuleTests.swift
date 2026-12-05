@testable import SwiftLintBuiltInRules
import SwiftLintCore
@testable import SwiftLintFramework
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SingleBareCatchRuleTests {
    @Test(arguments: [
        "do { try work() } catch { log(error) }",
        "func f() { do { try work() } catch { report(error); recover() } }",
        "for item in items { do { try work(item) } catch { report(error) } }",
    ])
    func reportsSelectedBareCatch(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SingleBareCatchRule().validate(file: file).count == 1)
    }

    @Test(arguments: [
        "do { try work() } catch {}",
        "do { try work() } catch { /* intentional */ }",
        "do { try work() } catch SomeError.expected { log(error) }",
        "do { try work() } catch SomeError.expected { log(error) } catch { recover(error) }",
        "func f() throws { do { try work() } catch { throw error } }",
        "func f() throws { do { try work() } catch { log(error); throw error } }",
        "for item in items { do { try work(item) } catch { continue } }",
        "for item in items { do { try work(item) } catch { if skip { continue }; report(error) } }",
        "do { try work() } catch { /* intentional */ log(error) }",
        "do { /* context */ try work() } catch { log(error) }",
        "do { try work() } catch { log(error) }; // explanation\n",
        "@MainActor func f() { do { try work() } catch { log(error) } }",
        "#example({ do { try work() } catch { log(error) } })",
        "#if DEBUG\ndo { try work() } catch { log(error) }\n#endif",
        "do {\n#if DEBUG\ntry work()\n#endif\n} catch { log(error) }",
        "do { try #example() } catch { log(error) }",
        "let text = \"do {} catch { log(error) }\"",
    ])
    func ignoresExcludedForms(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SingleBareCatchRule().validate(file: file).isEmpty)
    }

    @Test
    func skipsLabeledDoWrappedByAStatement() {
        let source = "func f() { outer: do { try work() } catch { log(error) } }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SingleBareCatchRule().validate(file: file).isEmpty)
    }

    @Test
    func skipsTypedDoThrows() {
        let source = "do throws(MyError) { try work() } catch { log(error) }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SingleBareCatchRule().validate(file: file).isEmpty)
    }

    @Test
    func semicolonCommentIsExcludedWithoutExcludingBareSemicolon() {
        let commented = SwiftLintFile(contents: "do { try work() } catch { log(error) }; // explanation\n")
        let uncommented = SwiftLintFile(contents: "do { try work() } catch { log(error) };\n")
        #expect(!commented.syntaxTree.hasError)
        #expect(!uncommented.syntaxTree.hasError)
        #expect(SingleBareCatchRule().validate(file: commented).isEmpty)
        #expect(SingleBareCatchRule().validate(file: uncommented).count == 1)
    }

    @Test
    func skipsThrowInsideNestedCatchBodyScope() {
        let source = "do { try work() } catch { let action = { throw error }; report(action) }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(SingleBareCatchRule().validate(file: file).isEmpty)
    }

    @Test
    func skipsMalformedDoCatch() {
        let file = SwiftLintFile(contents: "do { try work() } catch { let value = }")
        #expect(file.syntaxTree.hasError)
        #expect(SingleBareCatchRule().validate(file: file).isEmpty)
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() {
        let source = "// header\r\nlet emoji = \"😀\"; do { try work() } catch { log(error) }\r\n"
        let result = SingleBareCatchRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 37)
    }

    @Test
    func excludesEmptyBlocksButExistingRuleCanReportThem() {
        let file = SwiftLintFile(contents: "do { try work() } catch {}")
        #expect(SingleBareCatchRule().validate(file: file).isEmpty)
        #expect(NoEmptyBlockRule().validate(file: file).count == 1)
    }

    @Test
    func severityCanBeConfigured() throws {
        let rule = try SingleBareCatchRule(configuration: ["severity": "error"])
        let file = SwiftLintFile(contents: "do { try work() } catch { log(error) }")
        #expect(rule.validate(file: file).first?.severity == .error)
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func first() { do { try work() } catch { log(error) } }
        // swiftlint:disable single_bare_catch
        func disabled() { do { try work() } catch { log(error) } }
        // swiftlint:enable single_bare_catch
        func last() { do { try work() } catch { log(error) } }
        """
        let config = try #require(makeConfig(nil, SingleBareCatchRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test
    func untypedCatchCorrectionCanIntroduceAdvisory() {
        let source = """
        func f() {
            do { try work() } catch let error {
                log(error)
            }
        }
        """
        let expected = """
        func f() {
            do { try work() } catch {
                log(error)
            }
        }
        """
        let untyped = UntypedErrorInCatchRule()
        let bare = SingleBareCatchRule()
        let configuration = Configuration(
            rulesMode: .onlyConfiguration([UntypedErrorInCatchRule.identifier, SingleBareCatchRule.identifier]),
            allRulesWrapped: [(untyped, false), (bare, false)]
        )
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: configuration).collect(into: storage)
        let before = linter.styleViolations(using: storage)
        #expect(before.count == 1)
        #expect(before.first?.ruleIdentifier == UntypedErrorInCatchRule.identifier)
        let corrections = linter.correct(using: storage)
        #expect(corrections == [UntypedErrorInCatchRule.identifier: 1])
        #expect(file.contents == expected)

        let correctedFile = SwiftLintFile(contents: file.contents)
        let correctedStorage = RuleStorage()
        let correctedLinter = Linter(file: correctedFile, configuration: configuration).collect(into: correctedStorage)
        let after = correctedLinter.styleViolations(using: correctedStorage)
        #expect(after.count == 1)
        #expect(after.first?.ruleIdentifier == SingleBareCatchRule.identifier)
    }
}
