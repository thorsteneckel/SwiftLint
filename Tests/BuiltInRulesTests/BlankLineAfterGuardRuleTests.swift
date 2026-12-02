@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct BlankLineAfterGuardRuleTests {
    @Test
    func severityConfigurationIsRespected() throws {
        let file = SwiftLintFile(contents: "func f() { guard ready else { return }; action() }")
        let defaultRule = BlankLineAfterGuardRule()
        let warningRule = try BlankLineAfterGuardRule(configuration: ["severity": "warning"])
        let errorRule = try BlankLineAfterGuardRule(configuration: ["severity": "error"])

        #expect(defaultRule.validate(file: file).first?.severity == .warning)
        #expect(warningRule.validate(file: file).first?.severity == .warning)
        #expect(errorRule.validate(file: file).first?.severity == .error)
    }

    @Test
    func invalidSeverityIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: BlankLineAfterGuardRule.identifier)) {
            try BlankLineAfterGuardRule(configuration: ["severity": "invalid"])
        }
    }

    @Test
    func aBlankLineInOneBranchDoesNotSeparateAnotherBranch() {
        let source = """
        func f() {
            #if FIRST
            guard a else { return }

            #else
            guard b else { return }
            #endif
            action()
        }
        """
        let violations = BlankLineAfterGuardRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 8)
        #expect(violations.first?.location.character == 5)
    }

    @Test
    func docCommentsAtBranchBoundariesAllowFollowingBlankLines() {
        let source = """
        func f() {
            #if FIRST
            guard a else { return }
            /// End of first branch.

            #elseif SECOND
            guard b else { return }
            /// End of second branch.

            #else
            guard c else { return }
            /// End of last branch.

            #endif
            action()
        }
        """
        #expect(BlankLineAfterGuardRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func docCommentAttachedToFollowingItemRequiresEarlierBlankLine() {
        let source = """
        func f() {
            #if FIRST
            guard ready else { return }
            #endif
            /// Documents the next function.

            func next() {}
        }
        """
        let violations = BlankLineAfterGuardRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 7)
        #expect(violations.first?.location.character == 5)
    }

    @Test(arguments: ["//// Banner", "/*** Banner */", "/// A note.", "/** A note. */"])
    func aBlankLineAfterCommentBeforeExpressionSeparatesGuard(comment: String) {
        let source = "func f() {\n    guard ready else { return }\n    \(comment)\n\n    action()\n}"
        #expect(BlankLineAfterGuardRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: ["//// Banner", "/*** Banner */"])
    func aBlankLineAfterBannerBeforeDeclarationSeparatesGuard(comment: String) {
        let source = "func f() {\n    guard ready else { return }\n    \(comment)\n\n    func next() {}\n}"
        #expect(BlankLineAfterGuardRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: ["/// Explains next.", "/** Explains next. */"])
    func documentationBeforeDeclarationStillRequiresAnEarlierBlankLine(comment: String) {
        let source = "func f() {\n    guard ready else { return }\n    \(comment)\n\n    func next() {}\n}"
        let violations = BlankLineAfterGuardRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 5)
    }

    @Test(arguments: ["//// Banner", "/*** Banner */", "/// A note.", "/** A note. */"])
    func commentWithoutBlankLineDoesNotSeparateGuard(comment: String) {
        let source = "func f() {\n    guard ready else { return }\n    \(comment)\n    action()\n}"
        let violations = BlankLineAfterGuardRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 4)
    }

    @Test
    func docCommentBeforeConditionalDirectiveAllowsFollowingBlankLine() {
        let source = """
        func f() {
            guard ready else { return }
            /// A note before the directive.

            #if DEBUG
            action()
            #endif
        }
        """
        #expect(BlankLineAfterGuardRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func bannerAtBranchEndAllowsFollowingBlankLine() {
        let source = """
        func f() {
            #if DEBUG
            guard ready else { return }
            //// Banner

            #endif
            action()
        }
        """
        #expect(BlankLineAfterGuardRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func reportsUTF16ColumnAfterNonASCIIText() {
        let source = "func f() { let emoji = \"😀\"; guard ready else { return }; action() }"
        let violations = BlankLineAfterGuardRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 1)
        #expect(violations.first?.location.character == 59)
    }

    @Test(arguments: [
        "func f() { guard ready else { return }; action()",
        "let f = { guard ready else { return }; action()",
        "var value: Int { guard ready else { return 0 }; action()",
        "func f() {\n#if FIRST\nguard ready else { return }\naction()\n#endif",
    ])
    func skipsItemsInAnIncompleteEnclosingBody(contents: String) {
        let violations = BlankLineAfterGuardRule().validate(file: SwiftLintFile(contents: contents))
        #expect(violations.isEmpty)
    }

    @Test
    func checksAnIntactNestedBodyInsideAnIncompleteOuterBody() {
        let source = """
        func outer() {
            func inner() { guard ready else { return }; action() }
        """
        let violations = BlankLineAfterGuardRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 2)
    }

    @Test
    func checksAnIntactSwitchInsideAnIncompleteOuterBody() {
        let source = """
        func outer() {
            switch value {
            case 1:
                guard ready else { return }
                action()
            default: break
            }
        """
        let violations = BlankLineAfterGuardRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 5)
    }
}
