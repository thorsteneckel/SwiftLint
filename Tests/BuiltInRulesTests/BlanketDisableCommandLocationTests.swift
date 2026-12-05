import Foundation
import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct BlanketDisableCommandLocationTests {
    @Test(arguments: ["a", "😀", "🤵🏼‍♀️", "e\u{301}"])
    func reportsUTF16ColumnInTheCommand(prefixText: String) throws {
        let prefix = "let unused_import = \"\(prefixText)\"; // swiftlint:disable "
        let source = prefix + "unused_import - unused_import in a comment"
        let result = BlanketDisableCommandRule().validate(file: SwiftLintFile(contents: source))
        let violation = try #require(result.first { $0.reason.contains("'unused_import'") })
        #expect(violation.location.line == 1)
        #expect(violation.location.character == prefix.utf16.count + 1)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func reportsPhysicalLineAndColumnAfterLineBreaks(newline: String) throws {
        let prefix = "let unused_import = \"😀\"; // swiftlint:disable "
        let source = "let preceding = 1" + newline + prefix + "unused_import"
        let result = BlanketDisableCommandRule().validate(file: SwiftLintFile(contents: source))
        let violation = try #require(result.first { $0.reason.contains("'unused_import'") })
        #expect(violation.location.line == 2)
        #expect(violation.location.character == prefix.utf16.count + 1)
    }

    @Test
    func matchesWholeIdentifierRatherThanSuffix() throws {
        let prefix = "// swiftlint:disable unused_import_extra "
        let source = prefix + "unused_import"
        let result = BlanketDisableCommandRule().validate(file: SwiftLintFile(contents: source))
        let violation = try #require(result.first { $0.reason.contains("'unused_import'") })
        #expect(violation.location.character == prefix.utf16.count + 1)
    }

    @Test
    func usesFirstExactOccurrenceInsideCommand() throws {
        let prefix = "let unused_import = 1; // swiftlint:disable "
        let source = prefix + "unused_import unused_import"
        let result = BlanketDisableCommandRule().validate(file: SwiftLintFile(contents: source))
        let violation = try #require(result.first { $0.reason.contains("'unused_import'") })
        #expect(violation.location.character == prefix.utf16.count + 1)
    }
}
