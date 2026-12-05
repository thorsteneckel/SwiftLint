import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
@testable import SwiftLintFramework
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct VoidReturnDirectiveTests {
    private func lintAndCorrect(_ source: String) -> ([StyleViolation], String, Int) {
        let rule = ReturnValueFromVoidFunctionRule()
        let identifier = ReturnValueFromVoidFunctionRule.identifier
        let configuration = Configuration(
            rulesMode: .onlyConfiguration([identifier]),
            allRulesWrapped: [(rule, false)]
        )
        let file = SwiftLintFile(contents: source)
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: configuration).collect(into: storage)
        let violations = linter.styleViolations(using: storage)
        let corrections = linter.correct(using: storage)
        return (violations, file.contents, corrections[identifier] ?? 0)
    }

    @Test
    func correctsReturnAfterReenableWhenFileStartsDisabled() {
        let source = """
        // swiftlint:disable return_value_from_void_function
        func disabled() {
            return print("disabled")
        }
        // swiftlint:enable return_value_from_void_function
        func enabled() {
            return print("enabled")
        }
        """
        let expected = """
        // swiftlint:disable return_value_from_void_function
        func disabled() {
            return print("disabled")
        }
        // swiftlint:enable return_value_from_void_function
        func enabled() {
            print("enabled")
            return
        }
        """
        let (violations, result, count) = lintAndCorrect(source)
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 7)
        #expect(count == 1)
        #expect(result == expected)
        let (remainingViolations, resultAgain, secondCount) = lintAndCorrect(result)
        #expect(remainingViolations.isEmpty)
        #expect(secondCount == 0)
        #expect(resultAgain == expected)
    }

    @Test
    func preservesDisabledReturnInsideEnabledItemList() {
        let source = """
        func disabledBranch() {
            print("before")
            // swiftlint:disable return_value_from_void_function
            return print("disabled")
        }
        // swiftlint:enable return_value_from_void_function
        func enabledBranch() {
            return print("enabled")
        }
        """
        let expected = """
        func disabledBranch() {
            print("before")
            // swiftlint:disable return_value_from_void_function
            return print("disabled")
        }
        // swiftlint:enable return_value_from_void_function
        func enabledBranch() {
            print("enabled")
            return
        }
        """
        let (violations, result, count) = lintAndCorrect(source)
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 8)
        #expect(count == 1)
        #expect(result == expected)

        let (remainingViolations, resultAgain, secondCount) = lintAndCorrect(result)
        #expect(remainingViolations.isEmpty)
        #expect(secondCount == 0)
        #expect(resultAgain == expected)
    }

    @Test
    func preservesDisabledReturnInNestedFunctionWhenOuterReturnIsCorrected() {
        let source = """
        func outer() {
            func nested() {
                print("before")
                // swiftlint:disable return_value_from_void_function
                return print("disabled")
            }
            // swiftlint:enable return_value_from_void_function
            return print("outer")
        }
        """
        let expected = """
        func outer() {
            func nested() {
                print("before")
                // swiftlint:disable return_value_from_void_function
                return print("disabled")
            }
            // swiftlint:enable return_value_from_void_function
            print("outer")
            return
        }
        """
        let (violations, result, count) = lintAndCorrect(source)
        #expect(violations.count == 1)
        #expect(count == 1)
        #expect(result == expected)

        let (remainingViolations, resultAgain, secondCount) = lintAndCorrect(result)
        #expect(remainingViolations.isEmpty)
        #expect(secondCount == 0)
        #expect(resultAgain == expected)
    }

    @Test
    func preservesReturnDisabledOnItsOwnLine() {
        let source = """
        func disabledBranch() {
            print("before")
            return print("disabled") // swiftlint:disable:this return_value_from_void_function
        }
        func enabledBranch() {
            return print("enabled")
        }
        """
        let expected = """
        func disabledBranch() {
            print("before")
            return print("disabled") // swiftlint:disable:this return_value_from_void_function
        }
        func enabledBranch() {
            print("enabled")
            return
        }
        """
        let (violations, result, count) = lintAndCorrect(source)
        #expect(violations.count == 1)
        #expect(count == 1)
        #expect(result == expected)

        let (remainingViolations, resultAgain, secondCount) = lintAndCorrect(result)
        #expect(remainingViolations.isEmpty)
        #expect(secondCount == 0)
        #expect(resultAgain == expected)
    }

    @Test
    func correctsEnabledNestedAndOuterReturnsOnce() {
        let source = """
        func outer() {
            func nested() {
                return print("inner")
            }
            return print("outer")
        }
        """
        let expected = """
        func outer() {
            func nested() {
                print("inner")
                return
            }
            print("outer")
            return
        }
        """
        let (violations, result, count) = lintAndCorrect(source)
        #expect(violations.count == 2)
        #expect(count == 2)
        #expect(result == expected)

        let (remainingViolations, resultAgain, secondCount) = lintAndCorrect(result)
        #expect(remainingViolations.isEmpty)
        #expect(secondCount == 0)
        #expect(resultAgain == expected)
    }

    @Test
    func correctsEnabledNestedReturnBeforeDisabledOuterReturn() {
        let source = """
        func outer() {
            func nested() {
                return print("inner")
            }
            // swiftlint:disable return_value_from_void_function
            return print("outer")
        }
        """
        let expected = """
        func outer() {
            func nested() {
                print("inner")
                return
            }
            // swiftlint:disable return_value_from_void_function
            return print("outer")
        }
        """
        let (violations, result, count) = lintAndCorrect(source)
        #expect(violations.count == 1)
        #expect(count == 1)
        #expect(result == expected)

        let (remainingViolations, resultAgain, secondCount) = lintAndCorrect(result)
        #expect(remainingViolations.isEmpty)
        #expect(secondCount == 0)
        #expect(resultAgain == expected)
    }

    @Test(arguments: ["\n", "\r\n"])
    func respectsLongPrefixesAroundDirectives(newline: String) {
        for content in [String(repeating: "😀", count: 50), String(repeating: "a", count: 1101)] {
            let disabledStart = "    let first = \"\(content)\"; print(first) " +
                "// swiftlint:disable return_value_from_void_function"
            let disabledEnd = "    let second = \"\(content)\"; return print(second) " +
                "// swiftlint:enable return_value_from_void_function"
            let source = [
                "func disabledBranch() {",
                disabledStart,
                disabledEnd,
                "}",
                "func enabledBranch() {",
                "    return print(\"enabled\")",
                "}",
            ].joined(separator: newline)
            let expected = source.replacingOccurrences(
                of: "    return print(\"enabled\")", with: "    print(\"enabled\")\(newline)    return"
            )
            let (violations, result, count) = lintAndCorrect(source)
            #expect(violations.count == 1)
            #expect(count == 1)
            #expect(result == expected)
            let (remaining, resultAgain, secondCount) = lintAndCorrect(result)
            #expect(remaining.isEmpty)
            #expect(secondCount == 0)
            #expect(resultAgain == expected)
        }
    }
}
