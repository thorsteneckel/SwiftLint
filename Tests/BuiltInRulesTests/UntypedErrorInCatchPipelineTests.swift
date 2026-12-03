@testable import SwiftLintBuiltInRules
import SwiftLintCore
@testable import SwiftLintFramework
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UntypedErrorInCatchPipelineTests {
    private func correct(_ source: String) -> (String, Int) {
        let file = SwiftLintFile(contents: source)
        let rule = UntypedErrorInCatchRule()
        let configuration = Configuration(
            rulesMode: .onlyConfiguration([UntypedErrorInCatchRule.identifier]),
            allRulesWrapped: [(rule, false)]
        )
        let storage = RuleStorage()
        let linter = Linter(file: file, configuration: configuration).collect(into: storage)
        let corrections = linter.correct(using: storage)
        return (file.contents, corrections[UntypedErrorInCatchRule.identifier] ?? 0)
    }

    @Test
    func preservesDisabledCatchAndCRLFBytes() {
        let source = [
            "let emoji = \"😀\"",
            "// swiftlint:disable untyped_error_in_catch",
            "do { try work() } catch let error {",
            "    print(error)",
            "}",
            "// swiftlint:enable untyped_error_in_catch",
            "do { try work() } catch let error {",
            "    print(error)",
            "}",
        ].joined(separator: "\r\n")
        let expected = [
            "let emoji = \"😀\"",
            "// swiftlint:disable untyped_error_in_catch",
            "do { try work() } catch let error {",
            "    print(error)",
            "}",
            "// swiftlint:enable untyped_error_in_catch",
            "do { try work() } catch {",
            "    print(error)",
            "}",
        ].joined(separator: "\r\n")
        let (result, count) = correct(source)
        #expect(count == 1)
        #expect(result.utf8.elementsEqual(expected.utf8))
        let (again, secondCount) = correct(result)
        #expect(secondCount == 0)
        #expect(again.utf8.elementsEqual(result.utf8))
    }

    @Test
    func preservesDisabledCatchPastColumnLimit() {
        let longPrefix = "/*😀" + String(repeating: "a", count: 1100) + "*/ "
        let disabled = longPrefix + "do { try work() } catch let error {"
        let source = [
            "// swiftlint:disable:next untyped_error_in_catch",
            disabled,
            "    print(error)",
            "}",
            "do { try work() } catch let error {",
            "    print(error)",
            "}",
        ].joined(separator: "\n")
        let expected = [
            "// swiftlint:disable:next untyped_error_in_catch",
            disabled,
            "    print(error)",
            "}",
            "do { try work() } catch {",
            "    print(error)",
            "}",
        ].joined(separator: "\n")
        let (result, count) = correct(source)
        #expect(count == 1)
        #expect(result.utf8.elementsEqual(expected.utf8))
        let (again, secondCount) = correct(result)
        #expect(secondCount == 0)
        #expect(again.utf8.elementsEqual(result.utf8))
    }

    @Test(arguments: [
        "do { try work() } catch let captured {\n    print(captured)\n}",
        "do { try work() } catch var error {\n    print(error)\n}",
        "do { try work() } catch /* keep */ let error {\n    print(error)\n}",
        "do { try work() } catch let error { print(error) }",
        "do { try work() } catch let error {\n    print(#column, error)\n}",
    ])
    func leavesUnsafeCasesUnchanged(source: String) {
        let (result, count) = correct(source)
        #expect(count == 0)
        #expect(result.utf8.elementsEqual(source.utf8))
    }
}
