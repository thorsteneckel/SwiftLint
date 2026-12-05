import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ExternalXMLDocumentEntitiesRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesTheSourceConstructorAndEffectiveOption() throws {
        let path = URL.cwd.appending(path: "Input.swift")
        let code = """
            import Foundation
            #if canImport(FoundationXML)
            import FoundationXML
            #endif
            func fetchXML() -> String { "<root/>" }
            func decode(_ payload: Data, local: Data, text: String) throws {
                let source = payload
                let flags: XMLNode.Options = [.nodeLoadExternalEntitiesAlways, .nodePreserveWhitespace]
                _ = try XMLDocument(data: source, options: flags)
                _ = try XMLDocument(data: local, options: .nodeLoadExternalEntitiesAlways)
                _ = try XMLDocument(xmlString: text, options: .nodeLoadExternalEntitiesNever)
                _ = try XMLDocument(xmlString: fetchXML(), options: .nodeLoadExternalEntitiesAlways)
                let mixed: XMLNode.Options = [.nodeLoadExternalEntitiesNever, .nodeLoadExternalEntitiesAlways]
                _ = try XMLDocument(data: payload, options: mixed)
                _ = try XMLDocument(data: payload, options: [])
                let saved = URL(fileURLWithPath: "/sample.xml")
                _ = try XMLDocument(contentsOf: saved, options: .nodeLoadExternalEntitiesSameOriginOnly)
                do {
                    let payload = Data("<root/>".utf8)
                    _ = try XMLDocument(data: payload, options: .nodeLoadExternalEntitiesAlways)
                }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let names = ["App.decode(_:local:text:).payload", "App.fetchXML()"]
        let rule = try ExternalXMLDocumentEntitiesRule(configuration: ["untrusted_inputs": names])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [9, 12])
    }
}
