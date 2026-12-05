@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct TaskCommentSeparatorRuleTests {
    @Test
    func checksPhysicalCommentsAndWordBoundaries() {
        let cases: [(String, Int)] = [
            ("// FIXME", 1),
            ("// TODO:\tmessage", 1),
            ("// TODO:  ", 0),
            ("// TODO_legacy: message", 0),
            ("// TODOé: message", 0),
            ("// f\u{0131}xme: message", 0),
            ("// TODO(user):message", 1),
            ("// TODO(#123): describe", 0),
            ("// TODO missing\r\nlet value = 1 // fixme: repair", 2),
        ]
        for (contents, expectedCount) in cases {
            let results = TaskCommentSeparatorRule().validate(file: SwiftLintFile(contents: contents))
            #expect(results.count == expectedCount, "\(contents)")
        }
    }

    @Test
    func locatesTrailingMarkerAfterEmoji() {
        let prefix = "let emoji = \"🍋\" // "
        let results = TaskCommentSeparatorRule().validate(file: SwiftLintFile(contents: prefix + "FIXME:repair"))
        #expect(results.count == 1)
        #expect(results.first?.location.character == prefix.utf16.count + 1)
    }
}
