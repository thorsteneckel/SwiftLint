@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DirectReturnRuleTests {
    @Test(arguments: [
        "func f() -> Int { let result = first(), later = second(); return result }",
        "func f() -> Int { let earlier = first(), result = second(), later = third(); return result }",
    ])
    func reportsButDoesNotReorderLaterBindings(source: String) {
        let rule = DirectReturnRule()
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).count == 1)
        #expect(rule.correct(file: file) == 0)
        #expect(file.contents == source)
    }

    @Test
    func correctsLastBindingWithoutReorderingEarlierInitializers() {
        let source = """
        func f() -> Int {
            let earlier = first(), result = second()
            return result
        }
        """
        let expected = """
        func f() -> Int {
            let earlier = first()
            return second()
        }
        """
        let rule = DirectReturnRule()
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).count == 1)
        #expect(rule.correct(file: file) == 1)
        #expect(file.contents == expected)
        #expect(rule.correct(file: file) == 0)
        #expect(file.contents == expected)
    }
}
