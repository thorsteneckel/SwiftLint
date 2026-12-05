import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import SwiftParser
import SwiftSyntax
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct SyntaxNodeRangeRuleTests {
    @Test
    func accountsForTriviaAndMultibyteTextInFixIts() throws {
        let source = "  /* 🌍 */ let café = 1 // fin\n"
        let node = try #require(Parser.parse(source: source).statements.first)
        let bytes = Array(source.utf8)
        let range = node.trimmedRange
        let visible = bytes[range.lowerBound.utf8Offset..<range.upperBound.utf8Offset]
        #expect(String(bytes: visible, encoding: .utf8) == "let café = 1")
        #expect(range == node.positionAfterSkippingLeadingTrivia..<node.endPositionBeforeTrailingTrivia)
        #expect(node.range == node.position..<node.endPosition)
        #expect(node.range.lowerBound < range.lowerBound)
    }

    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesTheImportedRangeAndTheConsumerType() throws {
        let path = URL.cwd.appending(path: "Boundary.swift")
        let code = """
            struct AbsolutePosition: Comparable {
                let offset: Int
                static func < (lhs: Self, rhs: Self) -> Bool { lhs.offset < rhs.offset }
            }
            struct Syntax {
                let position, endPosition: AbsolutePosition
                var range: Range<AbsolutePosition> { position..<endPosition }
            }
            func inspect(_ node: Syntax, other: Syntax) {
                _ = node.position..<node.endPosition
                _ = node.position..<other.endPosition
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "SwiftSyntax", "-sdk", sdkPath(), path.filepath]
        let rule = SyntaxNodeRangeRule()
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [10])
        let unavailable = code.replacingOccurrences(of: "var range:", with: "var bounds:")
        try unavailable.write(to: path, atomically: true, encoding: .utf8)
        let older = try #require(SwiftLintFile(path: path, isTestFile: true))
        #expect(rule.validate(file: older, compilerArguments: args).isEmpty)
    }
}
