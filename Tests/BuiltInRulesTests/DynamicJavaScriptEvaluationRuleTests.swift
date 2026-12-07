import Foundation
import SourceKittenFramework
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules
@testable import SwiftLintCore

@Suite(.rulesRegistered)
struct DynamicJavaScriptEvaluationRuleTests {
    @Test
    func missingCompilerArguments() throws {
        let rule = try DynamicJavaScriptEvaluationRule(configuration: ["source_parameter_usrs": ["example"]])
        let file = SwiftLintFile(contents: "func f(_ userInput: String) { context.evaluateScript(userInput) }")
        #expect(rule.validate(file: file, compilerArguments: []).isEmpty)
    }

    #if os(macOS)
    private func systemSDKPath() throws -> String {
        let sdk = Process()
        let output = Pipe()
        sdk.executableURL = URL(filePath: "/usr/bin/xcrun")
        sdk.arguments = ["--show-sdk-path"]
        sdk.standardOutput = output
        try sdk.run()
        let sdkData = output.fileHandleForReading.readDataToEndOfFile()
        sdk.waitUntilExit()
        try #require(sdk.terminationStatus == 0)
        return try #require(String(data: sdkData, encoding: .utf8))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test(.temporaryDirectory, .sourceKitRequestsWithoutRule)
    func resolvedSourcesAndFrameworkSinks() throws {
        let directory = URL.cwd
        let path = directory.appending(path: "Client.swift")
        let source = #"""
            import Foundation; import JavaScriptCore
            import WebKit
            struct Other { func evaluateScript(_ s: String) {} }
            func js(_ context: JSContext, _ userInput: String) {
                context.evaluateScript(/*JS*/userInput)
                context.evaluateScript("f(\(userInput))")
                context.evaluateScript(userInput, withSourceURL: nil)
                context.evaluateScript("fixed")
                Other().evaluateScript(userInput)
            }
            func unrelated(_ context: JSContext, _ userInput: String) { context.evaluateScript(userInput) }
            func approvedBundleResource(_ context: JSContext) {
                guard let url = Bundle.main.url(forResource: "fixed", withExtension: "js"),
                      let script = try? String(contentsOf: url, encoding: .utf8) else { return }
                context.evaluateScript(script)
            }
            @MainActor func web(_ view: WKWebView, _ userInput: String) async throws {
                view.evaluateJavaScript(/*WK*/userInput, completionHandler: nil)
                view.evaluateJavaScript(userInput, in: nil, in: .page) { _ in }
                _ = try await view.evaluateJavaScript(userInput, in: nil, contentWorld: .page)
                view.callAsyncJavaScript("return x", arguments: ["x": userInput], in: nil, in: .page) { _ in }
            }
            """#
        try source.write(to: path, atomically: true, encoding: .utf8)
        let sdkPath = try systemSDKPath()
        let arguments = [
            "-module-name",
            "Client",
            "-sdk",
            sdkPath,
            "-module-cache-path",
            directory.appending(path: "ModuleCache").path,
            path.path,
        ]
        func sourceUSR(_ marker: String) throws -> String {
            let range = try #require(source.range(of: marker))
            let offset = source[..<range.upperBound].utf8.count
            let info = try Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(offset), arguments: arguments
            ).sendIfNotDisabled()
            return try #require(info["key.usr"] as? String)
        }
        let javaScript = try sourceUSR("/*JS*/")
        let web = try sourceUSR("/*WK*/")
        let rule = try DynamicJavaScriptEvaluationRule(configuration: ["source_parameter_usrs": [javaScript, web]])
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let violations = rule.validate(file: file, compilerArguments: arguments)
        #expect(violations.count == 6)
        #expect(violations.compactMap(\.location.line) == [5, 6, 7, 18, 19, 20])
    }
    #endif
}
