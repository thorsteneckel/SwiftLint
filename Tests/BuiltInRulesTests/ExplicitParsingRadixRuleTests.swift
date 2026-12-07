import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.sourceKitRequestsWithoutRule)
struct ExplicitParsingRadixRuleTests {
    @Test(arguments: [
        ("Int(text)", 10),
        ("Int(text, radix: 16)", 16),
        ("Int(text, radix: 2)", 2),
        ("Int(text, radix: 8)", 8),
        ("Swift.Int(text, radix: 0x10)", 16),
    ])
    func findsDirectParsing(source: String, radix: Int) throws {
        let visitor = ParsingRadixVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        let candidate = try #require(visitor.candidates.first)
        #expect(visitor.candidates.count == 1)
        #expect(candidate.radix == radix)
    }

    @Test(arguments: [
        "parseHex(text)",
        "Int(\"123\")",
        "Int(\"-ff\", radix: 16)",
        "Int(\"0xff\", radix: 16)",
        "Int(\"xyz\", radix: 16)",
        "Int(text, radix: base)",
        "Int(text.trimmingCharacters(in: spaces), radix: 16)",
    ])
    func ignoresUnconfiguredOrIndirectInputs(source: String) {
        let visitor = ParsingRadixVisitor(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        #expect(visitor.candidates.isEmpty)
    }

    @Test
    func checksRealStandardLibraryOverloads() throws {
        let source = """
            func parse(_ text: String, substring: Substring) {
                _ = Int(text)
                _ = Int(text, radix: 16)
                _ = Int(text, radix: 8)
                _ = Swift.Int(text, radix: 0x10)
                _ = Int(substring)
            }
            func parseHex(_ wrapped: String) -> Int? { Int(wrapped, radix: 16) }
            func useWrapper(_ text: String) -> Int? { parseHex(text) }
            """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".swift")
        defer { try? FileManager.default.removeItem(at: url) }
        try source.write(to: url, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: url, isTestFile: true))
        let arguments = [url.path]
        let prefix = try #require(source.range(of: "text"))
        let byteOffset = source[..<prefix.lowerBound].utf8.count
        let response = try Request.cursorInfoWithoutSymbolGraph(
            file: url.path, offset: ByteCount(byteOffset), arguments: arguments
        ).sendIfNotDisabled()
        let usr = try #require(response["key.usr"] as? String)
        let wrappedRange = try #require(source.range(of: "wrapped: String"))
        let wrappedResponse = try Request.cursorInfoWithoutSymbolGraph(
            file: url.path, offset: ByteCount(source[..<wrappedRange.lowerBound].utf8.count), arguments: arguments
        ).sendIfNotDisabled()
        let wrappedUSR = try #require(wrappedResponse["key.usr"] as? String)
        var rule = ExplicitParsingRadixRule()
        try rule.configuration.apply(configuration: ["hexadecimal_parameter_usrs": [usr, wrappedUSR]])
        let findings = rule.validate(file: file, compilerArguments: arguments)
        #expect(findings.count == 2)
        #expect(findings.map(\.location.line) == [2, 4])
        let subRange = try #require(source.range(of: "substring: Substring"))
        let subResponse = try Request.cursorInfoWithoutSymbolGraph(
            file: url.path, offset: ByteCount(source[..<subRange.lowerBound].utf8.count), arguments: arguments
        ).sendIfNotDisabled()
        let subUSR = try #require(subResponse["key.usr"] as? String)
        var binaryRule = ExplicitParsingRadixRule()
        try binaryRule.configuration.apply(configuration: ["binary_parameter_usrs": [usr, subUSR]])
        #expect(binaryRule.validate(file: file, compilerArguments: arguments).map(\.location.line) == [2, 3, 4, 5, 6])
        var octalRule = ExplicitParsingRadixRule()
        try octalRule.configuration.apply(configuration: ["octal_parameter_usrs": [usr]])
        #expect(octalRule.validate(file: file, compilerArguments: arguments).map(\.location.line) == [2, 3, 5])
        var conflictingRule = ExplicitParsingRadixRule()
        try conflictingRule.configuration.apply(configuration: [
            "octal_parameter_usrs": [usr],
            "hexadecimal_parameter_usrs": [usr],
        ])
        #expect(conflictingRule.validate(file: file, compilerArguments: arguments).isEmpty)
    }

    @Test
    func documentsStandardLibraryParsing() {
        #expect(Int("-ff", radix: 16) == -255)
        #expect(Int("+101", radix: 2) == 5)
        #expect(Int("0xff", radix: 16) == nil)
        #expect(Int("xyz", radix: 16) == nil)
        #expect(Int("123") == 123)
    }

    @Test
    func rejectsShadowedInitializer() throws {
        let source = """
            func Int(_ value: String) -> Swift.Int? { nil }
            func parse(_ text: String) { _ = Int(text) }
            """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".swift")
        defer { try? FileManager.default.removeItem(at: url) }
        try source.write(to: url, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: url, isTestFile: true))
        let range = try #require(source.range(of: "text: String"))
        let response = try Request.cursorInfoWithoutSymbolGraph(
            file: url.path, offset: ByteCount(source[..<range.lowerBound].utf8.count), arguments: [url.path]
        ).sendIfNotDisabled()
        let usr = try #require(response["key.usr"] as? String)
        var rule = ExplicitParsingRadixRule()
        try rule.configuration.apply(configuration: ["hexadecimal_parameter_usrs": [usr]])
        #expect(rule.validate(file: file, compilerArguments: [url.path]).isEmpty)
    }
}
