#if canImport(WebKit)
import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct WebViewScriptURLRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksOnlyResolvedWebKitNavigations() throws {
        let path = URL.cwd.appending(path: "Navigation.swift")
        let code = """
            import WebKit
            import Foundation
            struct Archive { func load(_ request: URLRequest) {} }
            @MainActor func navigate(_ view: WKWebView, _ external: URL, _ archive: Archive) {
                let scheme = "JaVaScRiPt:"
                guard let destination = URL(string: scheme) else { return }
                let request = URLRequest(url: destination)
                view.load(request)
                view.load(URLRequest(url: external))
                archive.load(request)
                view.load(URLRequest(url: URL(string: "https://example.org/javascript:")!))
                view.loadHTMLString(scheme, baseURL: nil)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        #expect(WebViewScriptURLRule().validate(file: file, compilerArguments: args).compactMap(\.location.line) == [8])
    }
}
#endif
