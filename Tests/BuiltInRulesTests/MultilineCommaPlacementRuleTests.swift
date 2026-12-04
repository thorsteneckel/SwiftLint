@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct MultilineCommaPlacementRuleTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func leadingSeparatorsRespectPhysicalLines(newline: String) throws {
        let rule = try MultilineCommaPlacementRule(configuration: ["position": "leading"])
        let source = ["call(first,", "    second", "    , third, fourth)"].joined(separator: newline)
        #expect(rule.validate(file: SwiftLintFile(contents: source)).count == 1)
    }

    @Test
    func nestedListsHaveIndependentSeparators() {
        let source = """
            let nested = [
                [one
                 , two],
                [one, two]
                , [three, four],
            ]
            """
        #expect(MultilineCommaPlacementRule().validate(file: SwiftLintFile(contents: source)).count == 2)
    }

    @Test
    func ignoresFinalCommaEvenWhenSeparatedByComments() throws {
        let source = "let values = [first /* note */\n    ,\n]"
        let file = SwiftLintFile(contents: source)
        let leading = try MultilineCommaPlacementRule(configuration: ["position": "leading"])
        #expect(MultilineCommaPlacementRule().validate(file: file).isEmpty)
        #expect(leading.validate(file: file).isEmpty)
    }
}
