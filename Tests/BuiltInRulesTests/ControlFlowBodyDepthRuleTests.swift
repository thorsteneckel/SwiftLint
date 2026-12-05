@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ControlFlowBodyDepthRuleTests {
    @Test
    func thresholdsAndSeverities() throws {
        let rule = try ControlFlowBodyDepthRule(configuration: ["warning": 1, "error": 2])
        let cases: [(String, ViolationSeverity?)] = [
            ("func f() { if a {} }", nil),
            ("func f() { if a { while b {} } }", .warning),
            ("func f() { if a { while b { for x in xs {} } } }", .error),
            ("func f() { switch value { case 0: if ready {}; default: break } }", .warning),
            ("func f() { do { work() } catch { switch value { case 0: if ready {}; default: break } } }", .error),
        ]
        for (source, expected) in cases {
            let result = rule.validate(file: SwiftLintFile(contents: source))
            #expect(result.count == (expected == nil ? 0 : 1))
            #expect(result.first?.severity == expected)
        }
    }

    @Test
    func defaultThresholdBoundaries() {
        let rule = ControlFlowBodyDepthRule()
        let cases: [(Int, ViolationSeverity?)] = [
            (3, nil),
            (4, .warning),
            (5, .warning),
            (6, .error),
        ]
        for (depth, expected) in cases {
            let blocks = String(repeating: "if ready { ", count: depth) + String(repeating: "}", count: depth)
            let file = SwiftLintFile(contents: "func f() { \(blocks) }")
            let result = rule.validate(file: file)
            #expect(result.count == (expected == nil ? 0 : 1))
            #expect(result.first?.severity == expected)
        }
    }

    @Test
    func elseIfIsASiblingButIfInsideElseIsNested() throws {
        let rule = try ControlFlowBodyDepthRule(configuration: ["warning": 1])
        let siblings = "func f() { if a {} else if b {} else if c {} else {} }"
        let nested = "func f() { if a {} else { if b {} } }"
        #expect(rule.validate(file: SwiftLintFile(contents: siblings)).isEmpty)
        let result = rule.validate(file: SwiftLintFile(contents: nested))
        #expect(result.count == 1)
        #expect(result.first?.reason.contains("depth is 2") == true)
    }

    @Test
    func controlExpressionInConditionStaysAtTheEnclosingDepth() throws {
        let rule = try ControlFlowBodyDepthRule(configuration: ["warning": 1])
        let source = "func f() { if (if ready { true } else { false }) { work() } }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test
    func reportsUTF16ColumnAfterEmojiOnCRLFLine() throws {
        let rule = try ControlFlowBodyDepthRule(configuration: ["warning": 1])
        let source = "// header\r\nlet emoji = \"😀\"; func f() { if a { if b {} } }\r\n"
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
        #expect(result.first?.location.character == 19)
    }

    @Test
    func siblingsUseMaximumInsteadOfSum() throws {
        let rule = try ControlFlowBodyDepthRule(configuration: ["warning": 1])
        let source = "func f() { if a {}; if b {}; for x in values {}; while ready {} }"
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func switchCasesAreSiblingsAndNestedBodiesAddDepth() throws {
        let rule = try ControlFlowBodyDepthRule(configuration: ["warning": 1])
        let siblings = SwiftLintFile(contents: "func f() { switch value { case 0: a(); case 1: b(); default: c() } }")
        let nested = SwiftLintFile(contents: "func f() { switch value { case 0: if ready {}; default: break } }")
        #expect(!siblings.syntaxTree.hasError)
        #expect(!nested.syntaxTree.hasError)
        #expect(rule.validate(file: siblings).isEmpty)
        let result = rule.validate(file: nested)
        #expect(result.count == 1)
        #expect(result.first?.reason.contains("depth is 2") == true)
    }

    @Test
    func catchesAreSiblingsAndNestedCatchesAddDepth() throws {
        let rule = try ControlFlowBodyDepthRule(configuration: ["warning": 1])
        let siblings = SwiftLintFile(contents: "func f() { do { work() } catch First.error { a() } catch { b() } }")
        let nested = SwiftLintFile(contents: "func f() { do { work() } catch { do { work() } catch { recover() } } }")
        #expect(!siblings.syntaxTree.hasError)
        #expect(!nested.syntaxTree.hasError)
        #expect(rule.validate(file: siblings).isEmpty)
        let result = rule.validate(file: nested)
        #expect(result.count == 1)
        #expect(result.first?.reason.contains("depth is 2") == true)
    }

    @Test
    func switchSubjectRemainsAtEnclosingDepth() throws {
        let rule = try ControlFlowBodyDepthRule(configuration: ["warning": 1])
        let source = "func f() { switch (if ready { 0 } else { 1 }) { case 0: break; default: break } }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test
    func guardDoAndDeferRemainTransparent() throws {
        let rule = try ControlFlowBodyDepthRule(configuration: ["warning": 1])
        let source = """
        func f() {
            guard ready else { if a {} else {} ; return }
            do { if b {} }
            defer { if c {} }
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test
    func nestedCallablesAndClosuresAreIndependent() throws {
        let rule = try ControlFlowBodyDepthRule(configuration: ["warning": 1])
        let source = """
        func outer() {
            if a {
                let action = { switch value { case 0: if c {}; default: break } }
                func inner() { do { work() } catch { if y {} } }
            }
        }
        """
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 4)
    }

    @Test
    func initializerIsCheckedSeparately() throws {
        let rule = try ControlFlowBodyDepthRule(configuration: ["warning": 1])
        let source = "struct S { init() { switch value { case 0: if ready {}; default: break } } }"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = rule.validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.reason.contains("depth is 2") == true)
    }

    @Test
    func conditionalCompilationUsesDeepestBranch() throws {
        let rule = try ControlFlowBodyDepthRule(configuration: ["warning": 2])
        let source = """
        func f() {
            if a {
            #if FIRST
                if b { if c {} }
            #else
                if d {}
            #endif
            }
        }
        """
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.reason.contains("depth is 3") == true)
    }

    @Test
    func conditionalCompilationInsideSwitchUsesDeepestBranch() throws {
        let rule = try ControlFlowBodyDepthRule(configuration: ["warning": 2])
        let source = """
        func f() {
            switch value {
            #if FIRST
            case 0: do { work() } catch { if retry {} }
            #else
            default: break
            #endif
            }
        }
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = rule.validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.reason.contains("depth is 3") == true)
    }

    @Test
    func skipsFunctionInsideMacroArgumentAndMalformedFunction() throws {
        let rule = try ControlFlowBodyDepthRule(configuration: ["warning": 1])
        let macro = SwiftLintFile(contents: "#example({ func f() { if a { if b {} } } })")
        #expect(!macro.syntaxTree.hasError)
        #expect(rule.validate(file: macro).isEmpty)
        let malformed = SwiftLintFile(contents: "func f() { if a { if b { let value = } } }")
        #expect(malformed.syntaxTree.hasError)
        #expect(rule.validate(file: malformed).isEmpty)
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        func first() { switch value { case 0: if ready {}; default: break } }
        // swiftlint:disable control_flow_body_depth
        func disabled() { do { work() } catch { if ready {} } }
        // swiftlint:enable control_flow_body_depth
        func last() { do { work() } catch { if ready {} } }
        """
        let config = try #require(makeConfig(["warning": 1], ControlFlowBodyDepthRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }
}
