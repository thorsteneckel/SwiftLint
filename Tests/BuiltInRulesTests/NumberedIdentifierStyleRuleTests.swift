@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct NumberedIdentifierStyleRuleTests {
    @Test
    func configuredStylesAndAllowedIdentifiers() throws {
        let file = SwiftLintFile(contents: "let frame_2 = 1; let frame3 = 2; let ipv6 = 3")
        let normal = NumberedIdentifierStyleRule()
        let snake = try NumberedIdentifierStyleRule(configuration: ["enforced_style": "snake_case"])
        let noDigits = try NumberedIdentifierStyleRule(configuration: [
            "enforced_style": "non_integer",
            "allowed_identifiers": ["ipv6"],
        ])
        #expect(normal.validate(file: file).count == 1)
        #expect(snake.validate(file: file).count == 2)
        #expect(noDigits.validate(file: file).count == 2)
    }

    @Test
    func checksOnlyTrailingNumbersAndAllowsUnderscoreNumber() throws {
        let source = "let frame_2width = 1; let frame2width = 2; let _1 = 3; let frame_2 = 4; let frame2 = 5"
        let file = SwiftLintFile(contents: source)
        let normal = NumberedIdentifierStyleRule()
        let snake = try NumberedIdentifierStyleRule(configuration: ["enforced_style": "snake_case"])
        let noDigits = try NumberedIdentifierStyleRule(configuration: ["enforced_style": "non_integer"])
        #expect(normal.validate(file: file).count == 1)
        #expect(snake.validate(file: file).count == 1)
        #expect(noDigits.validate(file: file).count == 2)
    }

    @Test
    func skipsOverriddenInitializersAndSubscripts() {
        let source = """
        class Base {
            init(_ input_1: Int) {}
            subscript(index_1: Int) -> Int { 0 }
        }
        class Child: Base {
            override init(_ input_2: Int) {
                let local_1 = input_2
                super.init(local_1)
            }
            override subscript(index_2: Int) -> Int {
                let local_2 = index_2
                return local_2
            }
        }
        """
        let result = NumberedIdentifierStyleRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [2, 3, 7, 11])
    }

    @Test
    func checksMacroDeclarationParameters() {
        let source = #"macro sample(_ value_1: Int) = #externalMacro(module: "M", type: "T")"#
        let result = NumberedIdentifierStyleRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.character == 16)
    }

    @Test
    func invalidConfigurationIsRejected() {
        #expect(throws: Issue.invalidConfiguration(ruleID: NumberedIdentifierStyleRule.identifier)) {
            try NumberedIdentifierStyleRule(configuration: ["enforced_style": "other"])
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: NumberedIdentifierStyleRule.identifier)) {
            try NumberedIdentifierStyleRule(configuration: ["allowed_identifiers": true])
        }
        #expect(throws: Issue.invalidConfiguration(ruleID: NumberedIdentifierStyleRule.identifier)) {
            try NumberedIdentifierStyleRule(configuration: ["check_methods": "yes"])
        }
    }

    @Test
    func checksDeclarationPatternsAndLocalParameterNames() {
        let source = """
        let global_1 = 0
        struct S {
            var member_1 = 0
            func method_1(external_1 local_1: Int, _ other_2: Int) {
                let (tuple_1, tuple_2) = (0, 0)
                for item_1 in [] as [Int] {}
                let closure = { (value_1: Int) in value_1 }
            }
        }
        enum Phase { case stage_1 }
        """
        let violations = NumberedIdentifierStyleRule().validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 10)
    }

    @Test
    func checkMethodsCanBeDisabled() throws {
        let source = "func run_1(_ input_1: Int) {}"
        let rule = try NumberedIdentifierStyleRule(configuration: ["check_methods": false])
        #expect(rule.validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test
    func disablesAndEnablesReporting() throws {
        let source = """
        let first_1 = 1
        // swiftlint:disable numbered_identifier_style
        let ignored_1 = 1
        // swiftlint:enable numbered_identifier_style
        let last_1 = 1
        """
        let config = try #require(makeConfig(nil, NumberedIdentifierStyleRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 2)
        #expect(result.compactMap(\.location.line).sorted() == [1, 5])
    }

    @Test
    func reportsUTF16Column() {
        let source = "let emoji = \"😀\"; let frame_1 = 1"
        let result = NumberedIdentifierStyleRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.character == 23)
    }
}
