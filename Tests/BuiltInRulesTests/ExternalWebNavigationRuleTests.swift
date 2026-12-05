#if os(macOS)
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ExternalWebNavigationRuleTests {
    private let selector = "c:@M@main@objc(cs)Fixture(im)webView:decidePolicyForNavigationAction:decisionHandler:"

    @Test
    func followsTheRegisteredNavigationRequestAndHandler() throws {
        let config = try #require(makeConfig([
            "severity": "error",
            "restricted_decider_usrs": [selector],
        ], "external_web_navigation"))
        let source = #"""
            import WebKit
            @MainActor final class Fixture: NSObject, WKNavigationDelegate {
                func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                             decisionHandler answer: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
                    guard let scheme = action.request.url?.scheme else { answer(.cancel); return }
                    let local = ["file", "about"]
                    if local.contains(scheme.lowercased()) { answer(.cancel); return }
                    answer(.allow)
                }
            }
            """#
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [8])
        #expect(findings.allSatisfy { $0.severity == .error })
        let intentional = try #require(makeConfig([:], "external_web_navigation"))
        #expect(violations(Example(code: source), config: intentional, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func honorsClosedSchemesAndUnknownDecisions() throws {
        let config = try #require(makeConfig(["restricted_decider_usrs": [selector]], "external_web_navigation"))
        let source = #"""
            import WebKit
            @MainActor final class Fixture: NSObject, WKNavigationDelegate {
                func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                             decisionHandler answer: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
                    let request = action.request
                    guard let url = request.url, url.scheme?.lowercased() == "https" else { answer(.cancel); return }
                    answer(.allow)
                }
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    #if compiler(>=6.2)
    @Test
    func handlesWebPageNavigationDeciding() throws {
        let usr = "s:4main11PageDeciderV12decidePolicy3for11preferencesSo018WKNavigationActionE0V6WebKit0jB0C" +
            "010NavigationI0V_AK0L11PreferencesVztYaF"
        let config = try #require(makeConfig(["restricted_decider_usrs": [usr]], "external_web_navigation"))
        let source = #"""
            import WebKit
            @available(macOS 26.0, *)
            struct PageDecider: WebPage.NavigationDeciding {
                func decidePolicy(for action: WebPage.NavigationAction,
                                  preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
                    if action.request.url?.scheme == "file" { return .cancel }
                    return .allow
                }
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true)
            .compactMap(\.location.line) == [7])
    }
    #endif

    @Test
    func recognizesPreferencesCallbacksAndAsyncActions() throws {
        let prefix = "c:@M@main@objc(cs)"
        let selectors = [
            prefix + "WithPreferences(im)webView:decidePolicyForNavigationAction:preferences:decisionHandler:",
            prefix + "AsyncDecision(im)webView:decidePolicyForNavigationAction:decisionHandler:",
        ]
        let config = try #require(makeConfig(["restricted_decider_usrs": selectors], "external_web_navigation"))
        let source = #"""
            import WebKit
            @MainActor final class WithPreferences: NSObject, WKNavigationDelegate {
                func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                             preferences: WKWebpagePreferences,
                             decisionHandler answer: @escaping @MainActor
                                (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
                    let alias = action
                    if alias.request.url?.scheme == "about" { answer(.cancel, preferences); return }
                    answer(.allow, preferences)
                }
            }
            @MainActor final class AsyncDecision: NSObject, WKNavigationDelegate {
                func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction)
                    async -> WKNavigationActionPolicy {
                    return .allow
                }
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true)
            .compactMap(\.location.line) == [9, 15])
    }
}
#endif
