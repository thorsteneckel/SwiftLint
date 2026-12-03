@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftLintFramework
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DirectReturnRuleTests {
    private func correctWithLinter(_ source: String) -> (String, Int) {
        let rule = DirectReturnRule()
        let identifier = DirectReturnRule.identifier
        let configuration = Configuration(
            rulesMode: .onlyConfiguration([identifier]),
            allRulesWrapped: [(rule, false)]
        )
        let file = SwiftLintFile(contents: source)
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: configuration).collect(into: storage)
        let corrections = linter.correct(using: storage)
        return (file.contents, corrections[identifier] ?? 0)
    }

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
    func reportsButDoesNotRewritePropertyWrapper() {
        let source = """
        @propertyWrapper
        struct Adjusted {
            private var storage: Int

            init(wrappedValue: Int) { storage = wrappedValue + 1 }

            var wrappedValue: Int {
                get { storage + 1 }
                set { storage = newValue }
            }
        }
        func f() -> Int {
            @Adjusted var result = 1
            return result
        }
        """
        let rule = DirectReturnRule()
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).count == 1)
        #expect(rule.correct(file: file) == 0)
        #expect(file.contents == source)
    }

    @Test
    func correctsOrdinarySingleBinding() {
        let source = """
        func f() -> Int {
            let result = produce()
            return result
        }
        """
        let expected = """
        func f() -> Int {
            return produce()
        }
        """
        let rule = DirectReturnRule()
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        #expect(rule.validate(file: file).count == 1)
        #expect(rule.correct(file: file) == 1)
        #expect(file.contents == expected)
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

    @Test(arguments: ["\n", "\r\n"])
    func linterPreservesDisableNextBindingAndCorrectsEnabledSibling(newline: String) {
        let source = [
            "// 😀 header",
            "func hidden() -> Int {",
            "    // swiftlint:disable:next direct_return",
            "    let hidden = produce()",
            "    return hidden",
            "}",
            "func visible() -> Int {",
            "    let visible = produce()",
            "    return visible",
            "}",
        ].joined(separator: newline)
        let expected = [
            "// 😀 header",
            "func hidden() -> Int {",
            "    // swiftlint:disable:next direct_return",
            "    let hidden = produce()",
            "    return hidden",
            "}",
            "func visible() -> Int {",
            "    return produce()",
            "}",
        ].joined(separator: newline)
        let (result, count) = correctWithLinter(source)
        #expect(count == 1)
        #expect(result == expected)
        let (again, secondCount) = correctWithLinter(result)
        #expect(secondCount == 0)
        #expect(again == expected)
    }

    @Test(arguments: ["\n", "\r\n"])
    func linterRespectsDisableAndEnableAcrossFunctions(newline: String) {
        let source = [
            "let emoji = \"😀\"",
            "// swiftlint:disable direct_return",
            "func hidden() -> Int {",
            "    let hidden = produce()",
            "    return hidden",
            "}",
            "// swiftlint:enable direct_return",
            "func visible() -> Int {",
            "    let visible = produce()",
            "    return visible",
            "}",
        ].joined(separator: newline)
        let expected = [
            "let emoji = \"😀\"",
            "// swiftlint:disable direct_return",
            "func hidden() -> Int {",
            "    let hidden = produce()",
            "    return hidden",
            "}",
            "// swiftlint:enable direct_return",
            "func visible() -> Int {",
            "    return produce()",
            "}",
        ].joined(separator: newline)
        let (result, count) = correctWithLinter(source)
        #expect(count == 1)
        #expect(result == expected)
        let (again, secondCount) = correctWithLinter(result)
        #expect(secondCount == 0)
        #expect(again == expected)
    }

    @Test(arguments: ["\n", "\r\n"])
    func linterPreservesDisabledNestedBindingWhenOuterBindingIsCorrected(newline: String) {
        let source = [
            "// 😀 header",
            "func outer() -> Int {",
            "    func nested() -> Int {",
            "        // swiftlint:disable:next direct_return",
            "        let hidden = produce()",
            "        return hidden",
            "    }",
            "    let visible = nested()",
            "    return visible",
            "}",
        ].joined(separator: newline)
        let expected = [
            "// 😀 header",
            "func outer() -> Int {",
            "    func nested() -> Int {",
            "        // swiftlint:disable:next direct_return",
            "        let hidden = produce()",
            "        return hidden",
            "    }",
            "    return nested()",
            "}",
        ].joined(separator: newline)
        let (result, count) = correctWithLinter(source)
        #expect(count == 1)
        #expect(result == expected)
        let (again, secondCount) = correctWithLinter(result)
        #expect(secondCount == 0)
        #expect(again == expected)
    }

    @Test(arguments: ["\n", "\r\n"])
    func linterPreservesDisabledReturnWhenBindingIsEnabled(newline: String) {
        let source = [
            "// 😀 header",
            "func example() -> Int {",
            "    let value = produce()",
            "    // swiftlint:disable:next direct_return",
            "    return value",
            "}",
        ].joined(separator: newline)
        let (result, count) = correctWithLinter(source)
        #expect(count == 0)
        #expect(result == source)
    }

    @Test(arguments: ["\n", "\r\n"])
    func linterPreservesDisabledTriviaBetweenBindingAndReturn(newline: String) {
        let source = [
            "// 😀 header",
            "func example() -> Int {",
            "    let value = produce()",
            "    // swiftlint:disable direct_return",
            "    // Keep this disabled comment in place.",
            "    // swiftlint:enable direct_return",
            "    return value",
            "}",
        ].joined(separator: newline)
        let (result, count) = correctWithLinter(source)
        #expect(count == 0)
        #expect(result == source)
    }

    @Test(arguments: ["\n", "\r\n"])
    func linterPreservesInlineDisabledBindingAndReturn(newline: String) {
        let source = [
            "// 😀 header",
            "func first() -> Int {",
            "    let value = produce() // swiftlint:disable:this direct_return",
            "    return value",
            "}",
            "func second() -> Int {",
            "    let value = produce()",
            "    return value // swiftlint:disable:this direct_return",
            "}",
        ].joined(separator: newline)
        let (result, count) = correctWithLinter(source)
        #expect(count == 0)
        #expect(result == source)
    }

    @Test(arguments: ["\n", "\r\n"])
    func linterCorrectsMultipleEnabledLevelsWithoutChangingDisabledNestedCode(newline: String) {
        let source = [
            "// 😀 header",
            "func outer() -> Int {",
            "    func disabled() -> Int {",
            "        // swiftlint:disable:next direct_return",
            "        let hidden = produce()",
            "        return hidden",
            "    }",
            "    func enabled() -> Int {",
            "        let inner = produce()",
            "        return inner",
            "    }",
            "    let result = enabled()",
            "    return result",
            "}",
        ].joined(separator: newline)
        let expected = [
            "// 😀 header",
            "func outer() -> Int {",
            "    func disabled() -> Int {",
            "        // swiftlint:disable:next direct_return",
            "        let hidden = produce()",
            "        return hidden",
            "    }",
            "    func enabled() -> Int {",
            "        return produce()",
            "    }",
            "    return enabled()",
            "}",
        ].joined(separator: newline)
        let (result, count) = correctWithLinter(source)
        #expect(count == 2)
        #expect(result == expected)
        let (again, secondCount) = correctWithLinter(result)
        #expect(secondCount == 0)
        #expect(again == expected)
    }
}
