import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct LeadingByteOrderMarkRuleTests {
    @Test(arguments: [
        "",
        "\n",
        "#!/usr/bin/swift\nprint(42)\n",
        "let café = \"😀\"\r\n",
        "\u{FEFF}let value = 1",
    ])
    func reportsSignatureOnDisk(body: String) throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
        defer { try? FileManager.default.removeItem(at: path) }
        try Data(("\u{FEFF}" + body).utf8).write(to: path)
        let configuration = try #require(makeConfig("error", LeadingByteOrderMarkRule.identifier))
        let eager = try #require(SwiftLintFile(path: path))
        for file in [eager, SwiftLintFile(pathDeferringReading: path)] {
            let violations = [file].violations(config: configuration)
            #expect(violations.count == 1)
            #expect(violations.first?.location == Location(file: path, line: 1, character: 1))
            #expect(violations.first?.severity == .error)
        }
    }

    @Test
    func respectsSourceChangesAndInlineCommands() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
        defer { try? FileManager.default.removeItem(at: path) }
        let file = SwiftLintFile(pathDeferringReading: path)
        let configuration = try #require(makeConfig(nil, LeadingByteOrderMarkRule.identifier))
        try Data("\u{FEFF}// swiftlint:disable:this leading_byte_order_mark\n".utf8).write(to: path)
        #expect([file].violations(config: configuration).isEmpty)
        file.write("\u{FEFF}let value = 1")
        #expect([file].violations(config: configuration).count == 1)
        file.append("\n")
        #expect([file].violations(config: configuration).count == 1)
        file.write("let value = \"\u{FEFF}\"")
        #expect([file].violations(config: configuration).isEmpty)
    }

    @Test
    func skipsUnreadableAndInvalidUTF8() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
        defer { try? FileManager.default.removeItem(at: path) }
        let rule = LeadingByteOrderMarkRule()
        let file = SwiftLintFile(pathDeferringReading: path)
        #expect(rule.validate(file: file).isEmpty)
        try Data([0xEF, 0xBB, 0xBF, 0xFF]).write(to: path)
        #expect(rule.validate(file: file).isEmpty)
    }
}
