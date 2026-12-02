@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DuplicateTupleAssignmentTargetRuleTests {
    @Test
    func severityConfigurationIsRespected() throws {
        let file = SwiftLintFile(contents: "func f() { var x = 0; (x, x) = (1, 2) }")
        let defaultRule = DuplicateTupleAssignmentTargetRule()
        let warningRule = try DuplicateTupleAssignmentTargetRule(configuration: ["severity": "warning"])
        let errorRule = try DuplicateTupleAssignmentTargetRule(configuration: ["severity": "error"])

        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(warningRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: DuplicateTupleAssignmentTargetRule.identifier)) {
            try DuplicateTupleAssignmentTargetRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "func f() { let emoji = \"😀\"; var x = 0; (x, x) = (1, 2) }"
        let violations = DuplicateTupleAssignmentTargetRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 45)
    }

    @Test
    func reportsEachRepetitionAndIgnoresDiscardTargets() {
        let source = """
        func f() {
            var x = 0
            (x, _, x, x) = (1, 2, 3, 4)
        }
        """
        let violations = DuplicateTupleAssignmentTargetRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 2)
        #expect(violations.map(\.location.line) == [3, 3])
        #expect(violations.map(\.location.character) == [12, 15])
    }

    @Test
    func nestedMutableShadowAndOuterBindingAreResolvedSeparately() {
        let source = """
        func f() {
            var x = 0
            if ready {
                var x = 1
                (x, x) = (1, 2)
            }
            (x, x) = (3, 4)
        }
        """
        let violations = DuplicateTupleAssignmentTargetRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 2)
        #expect(violations.map(\.location.line) == [5, 7])
        #expect(violations.map(\.location.character) == [13, 9])
    }

    @Test(arguments: [
        "func f() { var x = 0; if let x = value { (x, x) = (1, 2) } }",
        "func f() { var x = 0; let body = { [x] in (x, x) = (1, 2) } }",
        "func f() { var x = 0; let body = { (x: Int) in (x, x) = (1, 2) } }",
        "func f() { var x = 0; if ready { let `x` = 1; (x, x) = (1, 2) } }",
    ])
    func doesNotAssumeIdentityAcrossUncertainShadowing(source: String) {
        let violations = DuplicateTupleAssignmentTargetRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.isEmpty)
    }

    @Test
    func resolvesBindingsDeclaredWithinOneConditionalCompilationBranch() {
        let source = """
        func f() {
        #if FIRST
            var x = 0
            (x, x) = (1, 2)
        #endif
        }
        """
        let violations = DuplicateTupleAssignmentTargetRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 4)
        #expect(violations.first?.location.character == 9)
    }

    @Test
    func doesNotResolveAcrossConditionalCompilation() {
        let source = """
        func f() {
            var x = 0
        #if FIRST
            print(x)
        #endif
            (x, x) = (1, 2)
        }
        """
        let violations = DuplicateTupleAssignmentTargetRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.isEmpty)
    }

    @Test(arguments: [
        "func f() { var x = 0; (x, x) = (1, 2)",
        "let body = { var x = 0; (x, x) = (1, 2)",
        "func f() {\n#if FIRST\nvar x = 0\n(x, x) = (1, 2)\n#endif",
    ])
    func skipsIncompleteEnclosingBodies(source: String) {
        let violations = DuplicateTupleAssignmentTargetRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.isEmpty)
    }

    @Test
    func checksAnIntactInnerBlockInsideAnIncompleteOuterBody() {
        let source = """
        func f() {
            if ready { var x = 0; (x, x) = (1, 2) }
        """
        let violations = DuplicateTupleAssignmentTargetRule().validate(file: SwiftLintFile(contents: source))

        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 2)
    }
}
