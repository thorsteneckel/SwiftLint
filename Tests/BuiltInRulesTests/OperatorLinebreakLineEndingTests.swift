@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct OperatorLinebreakLineEndingTests {
    @Test(arguments: ["\n", "\r\n", "\r"])
    func measuresPhysicalLinesAndTrailingWhitespace(newline: String) throws {
        let measured = "let cafe\u{301} = value  \t"
        let lines = ["// header", "let a = b", measured, "let z = y"]
        for finalNewline in [false, true] {
            let source = lines.joined(separator: newline) + (finalNewline ? newline : "")
            let file = SwiftLintFile(contents: source)
            #expect(!file.syntaxTree.hasError)
            let below = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": measured.count - 1])
            let equal = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": measured.count])
            let above = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": measured.count + 1])
            #expect(below.validate(file: file).count == 1)
            #expect(equal.validate(file: file).isEmpty)
            #expect(above.validate(file: file).isEmpty)
        }
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func measuresAssignmentAtEndOfFile(newline: String) throws {
        let measured = "let cafe\u{301} = value  \t"
        for suffix in ["", newline] {
            let file = SwiftLintFile(contents: "// header" + newline + measured + suffix)
            #expect(!file.syntaxTree.hasError)
            let below = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": measured.count - 1])
            let equal = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": measured.count])
            let above = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": measured.count + 1])
            #expect(below.validate(file: file).count == 1)
            #expect(equal.validate(file: file).isEmpty)
            #expect(above.validate(file: file).isEmpty)
        }
    }

    @Test
    func countsUnicodeLineSeparatorAtEndOfFile() throws {
        let source = "let value = item; // comment\u{2028}"
        let file = SwiftLintFile(contents: source)
        #expect(!file.syntaxTree.hasError)
        let below = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": source.count - 1])
        let equal = try OperatorLinebreakRule(configuration: ["long_assignment_line_length": source.count])
        #expect(below.validate(file: file).count == 1)
        #expect(equal.validate(file: file).isEmpty)
    }
}
