import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ExternalXMLParserPolicyRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksTheFinalSettingsOnTheParserThatReadsTheInput() throws {
        let path = URL.cwd.appending(path: "Parser.swift")
        let code = """
            import Foundation
            #if canImport(FoundationXML)
            import FoundationXML
            #endif
            func decode(_ payload: Data, local: Data, text: String) -> Bool {
                let copy = payload
                let report = true
                let policy: XMLParser.ExternalEntityResolvingPolicy = .always
                let parser = XMLParser(data: copy)
                parser.shouldResolveExternalEntities = report
                parser.externalEntityResolvingPolicy = policy
                return parser.parse()
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let names = ["App.decode(_:local:text:).payload"]
        let rule = try ExternalXMLParserPolicyRule(configuration: ["untrusted_inputs": names])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [12])

        let restrictions = [
            "parser.shouldResolveExternalEntities = false",
            "parser.externalEntityResolvingPolicy = .never",
            "parser.allowedExternalEntityURLs = []",
        ]
        for (index, change) in restrictions.enumerated() {
            let restricted = code.replacingOccurrences(
                of: "return parser.parse()", with: change + "\nreturn parser.parse()"
            )
            let variant = URL.cwd.appending(path: "Restricted\(index).swift")
            try restricted.write(to: variant, atomically: true, encoding: .utf8)
            let updated = try #require(SwiftLintFile(path: variant, isTestFile: true))
            let arguments = ["-module-name", "App", "-sdk", sdkPath(), variant.filepath]
            #expect(rule.validate(file: updated, compilerArguments: arguments).isEmpty)
        }
    }

    @Test(.enabled(if: !Request.disableSourceKit))
    func followsTheScopeOfAnOptionalParserBinding() throws {
        let path = URL.cwd.appending(path: "Optional.swift")
        let code = """
            import Foundation
            #if canImport(FoundationXML)
            import FoundationXML
            #endif
            func read() -> Bool {
                let url = URL(string: "https://example.invalid/input.xml")!
                if let parser = XMLParser(contentsOf: url) {
                    parser.externalEntityResolvingPolicy = .always
                    parser.shouldResolveExternalEntities = true
                    return parser.parse()
                }
                return false
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = ExternalXMLParserPolicyRule()
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [10])
    }
}
