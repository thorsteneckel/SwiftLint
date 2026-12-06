@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct OperatorLinebreakRuleTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func checksDefaultPositionsAcrossPhysicalLineEndings(newline: String) {
        let source = ["let value", "  = first +", "  second", "let other =", "  first", "  + second"]
            .joined(separator: newline)
        let result = OperatorLinebreakRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        if newline == "\n" {
            #expect(result.compactMap(\.location.character).sorted() == [3, 11])
        }
    }

    @Test
    func checksIndependentConfiguredPositions() throws {
        let rule = try OperatorLinebreakRule(configuration: [
            "binary_operator_position": "trailing",
            "assignment_operator_position": "leading",
        ])
        let source = """
        let first =
          x
          + y
        let second
          = x +
            y
        """
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 3])
    }

    @Test(arguments: [
        "*=",
        "&*=",
        "/=",
        "%=",
        "+=",
        "&+=",
        "-=",
        "&-=",
        "<<=",
        "&<<=",
        ">>=",
        "&>>=",
        "&=",
        "^=",
        "|=",
    ])
    func appliesAssignmentPositionToWrittenStandardCompoundOperators(operation: String) throws {
        let trailing = try OperatorLinebreakRule(configuration: [
            "assignment_operator_position": "trailing",
            "binary_operator_position": "leading",
        ])
        let leading = try OperatorLinebreakRule(configuration: [
            "assignment_operator_position": "leading",
            "binary_operator_position": "trailing",
        ])
        let trailingSource = SwiftLintFile(contents: "value \(operation)\n  other")
        let leadingSource = SwiftLintFile(contents: "value\n  \(operation) other")
        #expect(!trailingSource.syntaxTree.hasError)
        #expect(!leadingSource.syntaxTree.hasError)
        #expect(trailing.validate(file: trailingSource).isEmpty)
        #expect(trailing.validate(file: leadingSource).count == 1)
        #expect(leading.validate(file: leadingSource).isEmpty)
        #expect(leading.validate(file: trailingSource).count == 1)
    }

    @Test(arguments: ["==", "!=", "<=", ">=", "~=", "<~="])
    func comparisonsAndUnknownSuffixOperatorsUseBinaryPosition(operation: String) throws {
        let leading = try OperatorLinebreakRule(configuration: [
            "assignment_operator_position": "trailing",
            "binary_operator_position": "leading",
        ])
        let trailing = try OperatorLinebreakRule(configuration: [
            "assignment_operator_position": "leading",
            "binary_operator_position": "trailing",
        ])
        let trailingSource = SwiftLintFile(contents: "let result = left \(operation)\n  right")
        let leadingSource = SwiftLintFile(contents: "let result = left\n  \(operation) right")
        #expect(!trailingSource.syntaxTree.hasError)
        #expect(!leadingSource.syntaxTree.hasError)
        #expect(leading.validate(file: leadingSource).isEmpty)
        #expect(leading.validate(file: trailingSource).count == 1)
        #expect(trailing.validate(file: trailingSource).isEmpty)
        #expect(trailing.validate(file: leadingSource).count == 1)
    }

    @Test(arguments: ["leading", "trailing"])
    func reportsAnOperatorAloneOnItsOwnLine(position: String) throws {
        let rule = try OperatorLinebreakRule(configuration: ["binary_operator_position": position])
        let file = SwiftLintFile(contents: "let value = first\n  +\n  second")
        let result = rule.validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
    }

    @Test
    func checksInitializersAndAssignmentsButNotTypeAliases() {
        let source = """
        let first
          = 1
        var second = 1
        second
          = 2
        func f(argument: Int
          = 1) {}
        typealias Element
          = Int
        """
        let result = OperatorLinebreakRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 3)
        #expect(result.compactMap(\.location.line).sorted() == [2, 5, 7])
    }

    @Test
    func doesNotRequireABreakForLongOrInternallyWrappedInitializers() {
        let longName = String(repeating: "a", count: 160)
        let longLine = SwiftLintFile(contents: "let value = \(longName)")
        let wrappedCall = SwiftLintFile(contents: "let value = call(\n  argument: 1\n)")
        #expect(!longLine.syntaxTree.hasError)
        #expect(!wrappedCall.syntaxTree.hasError)
        #expect(OperatorLinebreakRule().validate(file: longLine).isEmpty)
        #expect(OperatorLinebreakRule().validate(file: wrappedCall).isEmpty)
    }

    @Test
    func countsPhysicalLinesInsideCommentsWithoutInspectingCommentText() {
        let source = """
        let first = a + /* explanation
          continued */ b
        let second = a /* explanation
          continued */ + b
        // a +
        // b
        let text = "a +\\nb"
        """
        let result = OperatorLinebreakRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 1)
    }

    @Test
    func checksCustomAndMultipleBinaryOperators() {
        let source = """
        infix operator <~>: AdditionPrecedence
        let first = a <~>
          b *
          c
        """
        let result = OperatorLinebreakRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 3])
    }

    @Test
    func leavesPrefixPostfixAndTernaryOperatorsOutsideThePolicy() {
        let source = """
        let first = -value
        let second = optional!
        let third = condition ?
          first :
          second
        """
        #expect(OperatorLinebreakRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func skipsIncompleteBinaryExpressions() {
        let source = "func f() { let value = first +\n }"
        #expect(OperatorLinebreakRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksWrittenConditionalBranches() {
        let source = """
        #if DEBUG
        let first = a +
          b
        #else
        let second = c *
          d
        #endif
        """
        let result = OperatorLinebreakRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [2, 5])
    }

    @Test
    func checksBinaryOperatorsInMacroArgumentsAndBeforePrefixExpressions() {
        let source = """
        let first = #measure(a +
          b)
        let second = a +
          -b
        """
        let result = OperatorLinebreakRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 3])
    }

    @Test
    func honorsDisableAndEnableCommands() throws {
        let source = """
        let first = a +
          b
        // swiftlint:disable operator_linebreak
        let ignored = a +
          b
        // swiftlint:enable operator_linebreak
        let last = a +
          b
        """
        let config = try #require(makeConfig(nil, OperatorLinebreakRule.identifier, skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 7])
    }

    @Test
    func supportsSeverityAndRejectsUnknownPositions() throws {
        let file = SwiftLintFile(contents: "let value = first +\n  second")
        let rule = try OperatorLinebreakRule(configuration: ["severity": "error"])
        #expect(rule.validate(file: file).first?.severity == .error)
        #expect(throws: Issue.invalidConfiguration(ruleID: OperatorLinebreakRule.identifier)) {
            try OperatorLinebreakRule(configuration: ["binary_operator_position": "middle"])
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: OperatorLinebreakRule.identifier)) {
            try OperatorLinebreakRule(configuration: ["assignment_operator_position": "middle"])
        }
    }

    @Test
    func reportsColumnAfterUnicode() {
        let source = "let café = first +\n  second"
        let result = OperatorLinebreakRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 1)
        #expect(result.first?.location.character == 18)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func reviewsLongSimpleAssignmentsWithExplicitWidth(newline: String) throws {
        let source = ["let value = item", "let value2 = item", "other = item", "let next =", "  item"]
            .joined(separator: newline)
        let rule = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": 16])
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        if newline == "\n" {
            #expect(result.first?.location.character == 12)
        }
        #expect(OperatorLinebreakRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func checksDirectAssignmentsAndCallsThatWrapInternally() throws {
        let rule = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": 12])
        let source = """
        other = value
        let x = call(
          value
        )
        let first = a; let second = b
        """
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 4)
        #expect(result.compactMap(\.location.line).sorted() == [1, 2, 5, 5])
    }

    @Test
    func countsUnicodeCharactersAndUsesWholePhysicalLine() throws {
        let rule = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": 14])
        let source = "let café = foo\nlet caféa = foo"
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 2)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func checksSimpleTypedBindings(newline: String) throws {
        let rule = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": 14])
        let source = [
            "let value: Int = item",
            "let other: [Int] = item",
            "let noted: Int /* note */ = item",
            "@Wrapper var value: Int = item",
        ]
            .joined(separator: newline)
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.compactMap(\.location.line) == [1])
    }

    @Test
    func skipsUnsupportedAndCommentedLongAssignments() throws {
        let rule = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": 8])
        let source = """
        let text = "long string value"
        let first = value /* explanation */
        object.member = value
        typealias Element = SomeLongType
        func f(arg: Int = value) {}
        let already =
          value
        """
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: ["\n", "\r\n"])
    func reportsOneViolationWhenBothAssignmentPoliciesApply(newline: String) throws {
        let rule = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": 10])
        for source in ["let value\(newline)  = veryLongIdentifier", "value\(newline)  = veryLongIdentifier"] {
            let result = rule.validate(file: SwiftLintFile(contents: source))
            #expect(result.count == 1)
            if newline == "\n" {
                #expect(result.first?.location.line == 2)
                #expect(result.first?.location.character == 3)
            }
        }
    }

    @Test
    func usesCharacterCountAtAndAroundTheConfiguredLimit() throws {
        let source = "let cafe\u{301} = value"
        let length = source.count
        let file = SwiftLintFile(contents: source)
        let below = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": length - 1])
        let equal = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": length])
        let above = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": length + 1])
        #expect(below.validate(file: file).count == 1)
        #expect(equal.validate(file: file).isEmpty)
        #expect(above.validate(file: file).isEmpty)
    }

    @Test
    func skipsCompoundChainedAndAttributedAssignmentsForWidth() throws {
        let rule = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": 8])
        let source = """
        value += veryLongIdentifier
        first = second = veryLongIdentifier
        @Custom(longName: veryLongIdentifier) var value = item
        #measure(value = veryLongIdentifier)
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test
    func honorsDirectivesForLongAssignments() throws {
        let source = """
        let value = item
        // swiftlint:disable:next operator_linebreak
        let ignored = item
        let other = item
        """
        let options = ["long_assignment_line_length": 10]
        let config = try #require(makeConfig(options, OperatorLinebreakRule.identifier, skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 4])
    }

    @Test
    func longAssignmentDisableNextHasSuperfluousCounterexample() throws {
        let rule = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": 12])
        let config = try #require(makeConfig(["long_assignment_line_length": 12], OperatorLinebreakRule.identifier))
        for (statement, hasFinding) in [("let value = item", true), ("let x = y", false)] {
            let source = "// swiftlint:disable:next operator_linebreak\n" + statement
            let file = SwiftLintFile(contents: source)
            #expect(!file.syntaxTree.hasError)
            #expect(rule.validate(file: file).count == (hasFinding ? 1 : 0))
            let result = violations(Example(code: source), config: config)
            #expect(result.map(\.ruleIdentifier) == (hasFinding ? [] : ["superfluous_disable_command"]))
        }
    }

    @Test
    func rejectsNonpositiveWidthAndConflictingAssignmentPosition() throws {
        #expect(throws: Issue.invalidConfiguration(ruleID: OperatorLinebreakRule.identifier)) {
            try OperatorLinebreakRule(configuration: ["long_assignment_line_length": 0])
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: OperatorLinebreakRule.identifier)) {
            try OperatorLinebreakRule(configuration: ["long_assignment_line_length": -1])
        }
        let conflicting: [String: Any] = [
            "long_assignment_line_length": 80,
            "assignment_operator_position": "leading",
        ]
        #expect(throws: Issue.invalidConfiguration(ruleID: OperatorLinebreakRule.identifier)) {
            try OperatorLinebreakRule(configuration: conflicting)
        }
    }
}
