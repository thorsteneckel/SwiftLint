@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct MixedOperatorRangeBoundaryRuleTests {
    @Test(arguments: ["..<", "..."], ["+", "-", "*", "/"])
    func reportsBothOperatorOrders(range: String, arithmetic: String) {
        let sources = ["let x = 0\(range)n \(arithmetic) 1", "let x = a \(arithmetic) 1\(range)n"]
        for source in sources {
            let file = SwiftLintFile(contents: source)
            #expect(!file.syntaxTree.hasError)
            #expect(MixedOperatorRangeBoundaryRule().validate(file: file).count == 1)
        }
    }

    @Test(arguments: [
        "let x = 0..<n",
        "let x = 0..<(n - 1)",
        "let x = (start + 1)..<end",
        "let x = 0..<n - 1 + 2",
        "let x = 0..<n <+> 1",
        "let x = 0..<n - -1",
        "let x = 0..<foo(_:) - 1",
        "let x = 0..<n /* explanation */ - 1",
        "#if DEBUG\nlet x = 0..<n - 1\n#endif",
        "let x = #example(0..<n - 1)",
        #"let x = "\(0..<n - 1)""#,
        "let x = 0..<n -",
    ])
    func skipsOutsideTheSelectedScope(source: String) {
        #expect(MixedOperatorRangeBoundaryRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(arguments: [
        "let x = foo(0..<n - 1)",
        "let x = [0..<n - 1]",
        "let x = array[0..<n - 1]",
    ])
    func checksSimpleSequencesInSupportedEnclosingContexts(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(MixedOperatorRangeBoundaryRule().validate(file: file).count == 1)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func handlesPhysicalLineEndings(lineBreak: String) {
        let source = ["let initial = 1", "let emoji = \"😀\"; let café = 0..<n - 1"].joined(separator: lineBreak)
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let result = MixedOperatorRangeBoundaryRule().validate(file: file)
        #expect(result.count == 1)
        if lineBreak != "\r" {
            #expect(result.first?.location.line == 2)
            #expect(result.first?.location.character == 31)
        }
    }

    @Test
    func reportsAtTheRangeToken() {
        let file = SwiftLintFile(contents: "let x = 0..<n - 1")
        let result = MixedOperatorRangeBoundaryRule().validate(file: file)
        #expect(result.count == 1)
        #expect(result.first?.location.line == 1)
        #expect(result.first?.location.character == 10)
    }

    @Test
    func validNextDirectiveIsNotSuperfluous() throws {
        let source = """
        // swiftlint:disable:next mixed_operator_range_boundary
        let x = 0..<n - 1
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(MixedOperatorRangeBoundaryRule().validate(file: file).count == 1)
        let config = try #require(makeConfig(nil, MixedOperatorRangeBoundaryRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func validThisDirectiveSuppressesFinding() throws {
        let source = "let x = 0..<n - 1 // swiftlint:disable:this mixed_operator_range_boundary"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(MixedOperatorRangeBoundaryRule().validate(file: file).count == 1)
        let config = try #require(makeConfig(nil, MixedOperatorRangeBoundaryRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func validThisCommandInsideSequenceIsNotSuperfluous() throws {
        let source = """
        let x = 0..<n + // swiftlint:disable:this mixed_operator_range_boundary
            1
        """
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(MixedOperatorRangeBoundaryRule().validate(file: file).count == 1)
        let config = try #require(makeConfig(nil, MixedOperatorRangeBoundaryRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test(arguments: [
        "let x = 0..<n + // ordinary explanation\n    1",
        "let x = 0..<n + // swiftlint:disable:unknown mixed_operator_range_boundary\n    1",
        "let x = 0..<n /* swiftlint:disable:this mixed_operator_range_boundary */ + 1",
    ])
    func ordinaryAndInvalidInteriorCommentsStayExemptInLinter(source: String) throws {
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(MixedOperatorRangeBoundaryRule().validate(file: file).isEmpty)
        let config = try #require(makeConfig(nil, MixedOperatorRangeBoundaryRule.identifier))
        #expect(violations(Example(code: source), config: config).isEmpty)
    }

    @Test
    func intentionalCommentStillMakesDisableSuperfluous() throws {
        let source = "let x = 0..<n /* intentional */ - 1 // swiftlint:disable:this mixed_operator_range_boundary"
        let file = SwiftLintFile(contents: source)
        #expect(MixedOperatorRangeBoundaryRule().validate(file: file).isEmpty)
        let config = try #require(makeConfig(nil, MixedOperatorRangeBoundaryRule.identifier))
        #expect(violations(Example(code: source), config: config).map(\.ruleIdentifier) ==
                ["superfluous_disable_command"])
    }

    @Test
    func severityCanBeConfigured() throws {
        let file = SwiftLintFile(contents: "let x = 0..<n - 1")
        let rule = try MixedOperatorRangeBoundaryRule(configuration: ["severity": "error"])
        #expect(rule.validate(file: file).first?.severity == .error)
    }
}
