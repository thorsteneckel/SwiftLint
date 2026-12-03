@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct EmptyCatchHandlerRuleTests {
    @Test
    func reportsPositionAfterUnicodeAndCRLF() {
        let source = "// header\r\nlet emoji = \"😀\"; do { try work() } catch {}"
        let result = EmptyCatchHandlerRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 37)
    }

    @Test(arguments: [
        "do { try work() } catch {}",
        "do { try work() } catch SomeError.expected {}",
        "do throws(MyError) { try work() } catch {}",
        "func f() { outer: do { try work() } catch {} }",
    ])
    func reportsEmptyCatch(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(EmptyCatchHandlerRule().validate(file: file).count == 1)
    }

    @Test
    func checksEachCatchInAChain() {
        let source = "do { try work() } catch SomeError.first {} catch SomeError.second { recover() } catch {}"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(EmptyCatchHandlerRule().validate(file: file).count == 2)
    }

    @Test(arguments: [
        "do { try work() } catch { /* intentional */ }",
        "do { try work() } catch { // intentional\n }",
        "do { try work() } catch { recover(error) }",
        "do { try work() } catch { throw error }",
        "do { try work() } catch {} // explanation\n",
        "#example({ do { try work() } catch {} })",
        "@Feature({ do { try work() } catch {} }) func f() {}",
        "do { try work() } catch {\n#if FIRST\nrecover()\n#endif\n}",
    ])
    func skipsCommentsNonemptyBodiesAndMacroArguments(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(EmptyCatchHandlerRule().validate(file: file).isEmpty)
    }

    @Test
    func directiveProducesRawFindingAndIsNotSuperfluous() throws {
        let source = "do { try work() } catch {} // swiftlint:disable:this empty_catch_handler"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(EmptyCatchHandlerRule().validate(file: file).count == 1)

        let config = try #require(makeConfig(nil, EmptyCatchHandlerRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func intentionalCommentStillMakesDisableCommandSuperfluous() throws {
        let source = "do { try work() } catch { /* intentional */ } // swiftlint:disable:this empty_catch_handler"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(EmptyCatchHandlerRule().validate(file: file).isEmpty)

        let config = try #require(makeConfig(nil, EmptyCatchHandlerRule.identifier))
        let result = violations(Example(code: source), config: config)
        #expect(result.map(\.ruleIdentifier) == ["superfluous_disable_command"])
    }

    @Test(arguments: [
        "do { try work() } catch {} // ordinary explanation",
        "do { try work() } catch {} // swiftlint:disable:unknown empty_catch_handler",
        "do { try work() } catch {} /* swiftlint:disable:this empty_catch_handler */",
        "do { try work() } catch {} /// swiftlint:disable:this empty_catch_handler",
    ])
    func ordinaryCommentsAndUnrecognizedCommandsRemainExempt(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(EmptyCatchHandlerRule().validate(file: file).isEmpty)
    }

    @Test
    func unrelatedValidDirectiveDoesNotHideTheRawFinding() {
        let source = "do { try work() } catch {} // swiftlint:disable:this force_cast"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(EmptyCatchHandlerRule().validate(file: file).count == 1)
    }

    @Test
    func checksConditionalBranchesAsWritten() {
        let source = """
        #if FIRST
        do { try work() } catch {}
        #else
        do { try work() } catch SomeError.expected {}
        #endif
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = EmptyCatchHandlerRule().validate(file: file)
        #expect(result.compactMap(\.location.line).sorted() == [2, 4])
    }

    @Test
    func skipsMalformedCatch() {
        let file = SwiftLintFile(contents: "do { try work() } catch {")
        #expect(file.syntaxTree.hasError)
        #expect(EmptyCatchHandlerRule().validate(file: file).isEmpty)
    }

    @Test
    func canBeUsedIndependentlyOfNoEmptyBlock() throws {
        let file = SwiftLintFile(contents: "do { try work() } catch {}")
        let optionalEmptyBlockRule = NoEmptyBlockRule()
        let compactAllowed = try NoEmptyBlockRule(configuration: ["allow_compact_empty_blocks": true])
        #expect(EmptyCatchHandlerRule().validate(file: file).count == 1)
        #expect(optionalEmptyBlockRule.validate(file: file).count == 1)
        #expect(compactAllowed.validate(file: file).isEmpty)
    }

    @Test
    func honorsSeverityAndRejectsInvalidConfiguration() throws {
        let file = SwiftLintFile(contents: "do { try work() } catch {}")
        let rule = try EmptyCatchHandlerRule(configuration: ["severity": "error"])
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: EmptyCatchHandlerRule.identifier)) {
            try EmptyCatchHandlerRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func first() { do { try work() } catch {} }
        // swiftlint:disable empty_catch_handler
        func disabled() { do { try work() } catch {} }
        // swiftlint:enable empty_catch_handler
        func last() { do { try work() } catch {} }
        """
        let config = try #require(makeConfig(nil, EmptyCatchHandlerRule.identifier, skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
