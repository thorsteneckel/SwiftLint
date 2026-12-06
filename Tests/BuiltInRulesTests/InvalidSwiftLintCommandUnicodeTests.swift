@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct InvalidSwiftLintCommandUnicodeTests {
    @Test(arguments: [
        "let a = \"🤵🏼‍♀️\" // swiftlint:disable:this unused_import",
        "let a = \"🤵🏼‍♀️ 🤵🏼‍♀️\" // swiftlint:disable:this unused_import",
        "let a = \"😀😀\" // swiftlint:disable:this unused_import",
        "// 😀 swiftlint:disable:this unused_import",
        "// 😀/swiftlint:disable:this unused_import",
        "// 😀 /swiftlint:disable:this unused_import",
    ])
    func acceptsWhitespaceOrSlashAfterUnicode(source: String) {
        let file = SwiftLintFile(contents: source)
        #expect(file.commands.count == 1)
        #expect(InvalidSwiftLintCommandRule().validate(file: file).isEmpty)
    }

    @Test(arguments: [
        ("// 🤵🏼‍♀️swiftlint:disable:this unused_import", 11),
        ("// 🤵🏼‍♀️ 🤵🏼‍♀️swiftlint:disable:this unused_import", 19),
        ("// 😀 xswiftlint:disable:this unused_import", 8),
        ("//  \u{0301}swiftlint:disable:this unused_import", 6),
        ("// /\u{0301}swiftlint:disable:this unused_import", 6),
        ("// a\u{0301}swiftlint:disable:this unused_import", 6),
        ("let a = \"😀😀\" // xswiftlint:disable:this unused_import", 20),
    ])
    func reportsInvalidPrefixAtUTF16Column(source: String, column: Int) {
        let result = InvalidSwiftLintCommandRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.location.line == 1)
        #expect(result.first?.location.character == column)
        #expect(result.first?.reason == "swiftlint command should be preceded by whitespace or a comment character")
    }

    @Test
    func reportsBothInvalidPrefixAndInvalidCommand() {
        let source = "// 🤵🏼‍♀️swiftlint:invalid unused_import"
        let result = InvalidSwiftLintCommandRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 2)
        #expect(result.map(\.location.character) == [11, 11])
        #expect(result.contains { $0.reason == "swiftlint command does not have a valid action" })
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func checksPhysicalLinesAfterUnicode(lineBreak: String) {
        let source = [
            "let value = \"🤵🏼‍♀️\"",
            "// 🤵🏼‍♀️swiftlint:disable:this unused_import",
            "let other = 1",
            "// 🤵🏼‍♀️ 🤵🏼‍♀️swiftlint:disable:this unused_import",
        ].joined(separator: lineBreak)
        let result = InvalidSwiftLintCommandRule().validate(file: SwiftLintFile(contents: source))
        #expect(result.map(\.location.line) == [2, 4])
        #expect(result.map(\.location.character) == [11, 19])
    }

    @Test
    func checksUnicodePrefixThroughLinter() throws {
        let source = "let a = \"😀😀\" // xswiftlint:disable:this unused_import"
        let config = try #require(makeConfig(nil, InvalidSwiftLintCommandRule.identifier,
                                             skipDisableCommandTests: true))
        let result = violations(Example(code: source), config: config)
        #expect(result.count == 1)
        #expect(result.first?.location.character == 20)
    }
}
