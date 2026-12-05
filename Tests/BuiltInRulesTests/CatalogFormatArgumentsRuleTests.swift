import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

#if os(macOS)
@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct CatalogFormatArgumentsRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksSelectedTranslationsAndKnownFormatKeys() throws {
        let path = URL.cwd.appending(path: "Telemetry.swift")
        let catalog = URL.cwd.appending(path: "Localizable.xcstrings")
        let code = """
            import Foundation
            func render(_ n: Int32, _ flag: Bool, _ unknown: String) {
                let key = flag ? "count" : "valid"
                let selected = NSLocalizedString(key, comment: "")
                _ = String(format: selected, n)
                _ = String(format: NSLocalizedString("valid", comment: ""), n)
                _ = String(format: NSLocalizedString("pair", comment: ""), n)
                _ = String(format: NSLocalizedString(unknown, comment: ""), n)
            }
            """
        let data = #"""
            {"sourceLanguage":"en","version":"1.0","strings":{
              "count":{"localizations":{"en":{"stringUnit":{"state":"translated","value":"Count %d"}},
                                        "de":{"stringUnit":{"state":"translated","value":"Anzahl %@"}}}},
              "valid":{"localizations":{"en":{"stringUnit":{"state":"translated","value":"Done %% %1$d"}}}},
              "pair":{"localizations":{"en":{"stringUnit":{"state":"translated","value":"%1$d / %2$d"}}}}
            }}
            """#
        try code.write(to: path, atomically: true, encoding: .utf8)
        try data.write(to: catalog, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = try CatalogFormatArgumentsRule(configuration: ["catalogs": [catalog.filepath]])
        let findings = rule.validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [5, 7])
        #expect(findings.first?.reason.contains("de format for `count`") == true)
        #expect(CatalogFormatArgumentsRule().validate(file: file, compilerArguments: args).isEmpty)
    }
}
#endif
