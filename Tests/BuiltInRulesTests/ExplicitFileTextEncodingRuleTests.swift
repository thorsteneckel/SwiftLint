@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ExplicitFileTextEncodingRuleTests {
    @Test
    func checksOnlyDeclaredFileFormats() throws {
        let config = try #require(makeConfig(["utf8_extensions": [".JSON"]], ExplicitFileTextEncodingRule.identifier))
        let example = Example(code: """
            import Foundation
            func read(_ path: String) throws {
                let name = "settings.json"
                let url = URL(fileURLWithPath: name)
                _ = try String(contentsOf: url)
                _ = try String(contentsOfFile: "CONFIG.JSON")
                _ = try String(contentsOfFile: "notes.txt")
                _ = try String(contentsOfFile: path)
                _ = try String(contentsOf: url, encoding: .utf8)
                _ = try String(contentsOf: URL(string: "https://example.com/settings.json")!)
            }
            """)
        let findings = violations(example, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [5, 6])
    }

    @Test
    func excludesUnrelatedInitializersAndMutablePaths() throws {
        let config = try #require(makeConfig(["utf8_extensions": ["txt"]], ExplicitFileTextEncodingRule.identifier))
        let example = Example(code: """
            import Foundation
            struct Local { init(contentsOfFile: String) {} }
            func read(_ newPath: String) throws {
                var path = "one.txt"
                path = newPath
                _ = try String(contentsOfFile: path)
                _ = Local(contentsOfFile: "one.txt")
            }
            """)
        #expect(violations(example, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
