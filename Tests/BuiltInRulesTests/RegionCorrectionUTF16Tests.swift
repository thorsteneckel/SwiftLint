import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
@testable import SwiftLintFramework
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RegionCorrectionUTF16Tests {
    private func correct(_ source: String) -> (String, Int) {
        let file = SwiftLintFile(contents: source)
        let rule = ReturnArrowWhitespaceRule()
        let configuration = Configuration(
            rulesMode: .onlyConfiguration(["return_arrow_whitespace"]),
            allRulesWrapped: [(rule, false)]
        )
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: configuration).collect(into: storage)
        let corrections = linter.correct(using: storage)
        return (file.contents, corrections["return_arrow_whitespace"] ?? 0)
    }

    private func correctWithRewriter(_ source: String) -> (String, Int) {
        let file = SwiftLintFile(contents: source)
        let rule = EmptyParametersRule()
        let configuration = Configuration(
            rulesMode: .onlyConfiguration(["empty_parameters"]),
            allRulesWrapped: [(rule, false)]
        )
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: configuration).collect(into: storage)
        let corrections = linter.correct(using: storage)
        return (file.contents, corrections["empty_parameters"] ?? 0)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func doesNotCorrectDisabledCodeBeforeEnable(newline: String) {
        for content in [String(repeating: "😀", count: 50), String(repeating: "a", count: 1_100)] {
            let line = "let text = \"\(content)\"; func f()->Int { 0 } // swiftlint:enable return_arrow_whitespace"
            let source = "let header = 0" + newline + "// swiftlint:disable return_arrow_whitespace" + newline +
                line + newline
            let (result, count) = correct(source)
            #expect(count == 0)
            #expect(result == source)
        }
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func rewriterDoesNotCorrectDisabledCodeBeforeEnable(newline: String) {
        for content in [String(repeating: "😀", count: 50), String(repeating: "a", count: 1_100)] {
            let line = "let text = \"\(content)\"; let callback: (Void) -> Void = {} " +
                "// swiftlint:enable empty_parameters"
            let source = "let header = 0" + newline + "// swiftlint:disable empty_parameters" + newline +
                line + newline
            let (result, count) = correctWithRewriter(source)
            #expect(count == 0)
            #expect(result == source)
        }
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func rewriterCorrectsEnabledCodeBeforeDisable(newline: String) {
        for content in [String(repeating: "😀", count: 50), String(repeating: "a", count: 1_100)] {
            let line = "let text = \"\(content)\"; let callback: (Void) -> Void = {} " +
                "// swiftlint:disable empty_parameters"
            let source = line + newline
            let (result, count) = correctWithRewriter(source)
            #expect(count == 1)
            #expect(result == source.replacingOccurrences(of: "(Void) -> Void", with: "() -> Void"))
        }
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func correctsEnabledCodeBeforeDisable(newline: String) {
        for content in [String(repeating: "😀", count: 50), String(repeating: "a", count: 1_100)] {
            let line = "let text = \"\(content)\"; func f()->Int { 0 } // swiftlint:disable return_arrow_whitespace"
            let source = line + newline
            let (result, count) = correct(source)
            #expect(count == 1)
            #expect(result == source.replacingOccurrences(of: "f()->Int", with: "f() -> Int"))
        }
    }
}
