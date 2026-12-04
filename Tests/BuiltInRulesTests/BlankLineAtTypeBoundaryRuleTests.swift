@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct BlankLineAtTypeBoundaryRuleTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func keepsDocumentationAndAttributesWithTheSecondDeclaration(lineBreak: String) {
        let lines = ["struct Item {}", "/// Loads an item.", "@MainActor", "func load() {}"]
        let rule = BlankLineAtTypeBoundaryRule()
        let adjacent = SwiftLintFile(contents: lines.joined(separator: lineBreak))
        #expect(rule.validate(file: adjacent).count == 1)
        let spaced = [lines[0], " \t"] + Array(lines.dropFirst())
        #expect(rule.validate(file: SwiftLintFile(contents: spaced.joined(separator: lineBreak))).isEmpty)
    }

    @Test
    func checksEachMemberCompilationBranchIndependently() {
        let code = """
            struct Outer {
                #if DEBUG
                func load() {}
                struct Cache {}
                #else
                struct Cache {}
                #endif
                func cleanup() {}
            }
            """
        let violations = BlankLineAtTypeBoundaryRule().validate(file: SwiftLintFile(contents: code))
        #expect(violations.compactMap(\.location.line) == [4])
    }
}
