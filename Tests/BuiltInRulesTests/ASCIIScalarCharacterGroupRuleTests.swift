import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ASCIIScalarCharacterGroupRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesTheExactScalarSet() throws {
        let path = URL.cwd.appending(path: "Groups.swift")
        let code = """
            import Foundation
            func check(_ scalar: Unicode.Scalar) {
                let digits = "9876543210"
                let set = CharacterSet(charactersIn: digits)
                _ = set.contains(scalar)
                _ = CharacterSet(charactersIn: "0123456789ABCDEFabcdef").contains(scalar)
                _ = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz").contains(scalar)
                _ = CharacterSet(charactersIn: "0123456789\u{FF10}").contains(scalar)
                _ = CharacterSet(charactersIn: "abcdefghijklmnopqrs\u{017F}uvwxyz").contains(scalar)
                _ = CharacterSet.decimalDigits.contains(scalar)
                _ = "0123456789".contains(Character(scalar))
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let messages = ASCIIScalarCharacterGroupRule().validate(file: file, compilerArguments: args)
        #expect(messages.compactMap(\.location.line) == [5, 6, 7])
    }

    @Test(.enabled(if: !Request.disableSourceKit))
    func resolvesLocalAliasesThroughSymlinkedSourcePath() throws {
        let source = URL.cwd.appending(path: "ASCIIOriginal.swift")
        let alias = URL.cwd.appending(path: "ASCIILink.swift")
        try """
            import Foundation
            func check(_ scalar: Unicode.Scalar) {
                let digits = "0123456789"
                let set = CharacterSet(charactersIn: digits)
                _ = set.contains(scalar)
            }
            """.write(to: source, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source)
        for path in [source, alias] {
            let file = try #require(SwiftLintFile(path: path, isTestFile: true))
            let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
            let findings = ASCIIScalarCharacterGroupRule().validate(file: file, compilerArguments: args)
            #expect(findings.compactMap(\.location.line) == [5])
        }
    }

    @Test
    func preservesInternationalInputBoundaries() {
        #expect(CharacterSet.decimalDigits.contains("９"))
        #expect(!ASCIIMembership.decimal.contains("９"))
        #expect(CharacterSet.letters.contains("Ω"))
        #expect(!ASCIIMembership.letters.contains("Ω"))
        #expect(ASCIIMembership.hexadecimal.contains("F"))
        #expect(!ASCIIMembership.hexadecimal.contains("Ｆ"))
        #expect(ASCIIMembership.whitespace.contains("\t"))
        #expect(!ASCIIMembership.whitespace.contains("\u{00A0}"))
    }
}
