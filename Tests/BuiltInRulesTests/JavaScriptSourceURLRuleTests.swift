#if canImport(JavaScriptCore)
import Foundation
import SourceKittenFramework
import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct JavaScriptSourceURLRuleTests {
    private var fixtureSource: String {
        """
            import Foundation
            import JavaScriptCore
            struct ScriptLoader {
                static func load(_ url: URL) -> String {
                    (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                }
                static func load(_ value: Int) -> String { String(value) }
                static func loadThrowing(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }
                static func virtual(_ url: URL) -> String {
                    url.absoluteString == "app-script://example" ? "validScript()" : ""
                }
                static func privateScript(_ url: URL) -> String {
                    (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                }
            }
            struct OtherLoader {
                static func load(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
            }
            struct OtherContext { func evaluateScript(_ source: String) {} }
            func run(_ context: JSContext, _ other: OtherContext, _ resourceURL: URL, _ privateURL: URL,
                     _ virtualURL: URL, _ number: Int) throws {
                context.evaluateScript(ScriptLoader.load(resourceURL))
                context.evaluateScript(ScriptLoader.virtual(virtualURL))
                context.evaluateScript(try ScriptLoader.loadThrowing(resourceURL))
                context.evaluateScript(try? ScriptLoader.loadThrowing(resourceURL))
                context.evaluateScript(try! ScriptLoader.loadThrowing(resourceURL))
                context.evaluateScript(ScriptLoader.privateScript(privateURL))
                context.evaluateScript(ScriptLoader.load(number))
                context.evaluateScript(OtherLoader.load(resourceURL))
                context.evaluateScript(ScriptLoader.load(resourceURL), withSourceURL: resourceURL)
                other.evaluateScript(ScriptLoader.load(resourceURL))
                let load = { (_: URL) in "anonymous" }
                context.evaluateScript(load(resourceURL))
                context.evaluateScript("anonymous")
            }
            """
    }

    @Test
    func checksOnlyConfiguredLoaderAndUnattributedJavaScriptCoreCalls() throws {
        let source = fixtureSource
        let path = URL.cwd.appending(path: "JavaScriptFixture.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let arguments = ["-module-name", "RuleFixture", "-sdk", sdkPath(), path.filepath]
        var rule = JavaScriptSourceURLRule()
        let loaderUSRs = [
            "s:11RuleFixture12ScriptLoaderV4loadySS10Foundation3URLVFZ",
            "s:11RuleFixture12ScriptLoaderV4loadySSSiFZ",
            "s:11RuleFixture12ScriptLoaderV12loadThrowingySS10Foundation3URLVKFZ",
            "s:11RuleFixture12ScriptLoaderV7virtualySS10Foundation3URLVFZ",
        ]
        try rule.configuration.apply(configuration: ["script_loader_usrs": loaderUSRs])
        let findings = rule.validate(file: file, compilerArguments: arguments)
        let lines = source.components(separatedBy: "\n")
        let expected = try [
            "ScriptLoader.load(resourceURL))",
            "ScriptLoader.virtual(virtualURL))",
            "try ScriptLoader.loadThrowing(resourceURL))",
        ]
            .map { fragment in try #require(lines.firstIndex { $0.contains(fragment) }) + 1 }
        #expect(findings.map(\.location.line) == expected)
        #expect(findings.allSatisfy { $0.reason == JavaScriptSourceURLRule.description.description })
        #expect(JavaScriptSourceURLRule().validate(file: file, compilerArguments: arguments).isEmpty)
        #expect(rule.validate(file: file, compilerArguments: []).isEmpty)
    }
}
#endif
