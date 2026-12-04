import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DelegateCompletionCountRuleTests {
    #if os(macOS)
        @Test
        func locatesMissingReturnsAndFallthrough() throws {
            let config = try #require(makeConfig(["severity": "error"], "delegate_completion_count"))
            let source = #"""
                import Foundation
                final class Returns: NSObject, URLSessionDataDelegate {
                    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                              completionHandler reply: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
                        guard response.expectedContentLength >= 0 else { return }
                        reply(.allow)
                    }
                }
                final class Drops: NSObject, URLSessionDataDelegate {
                    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                              completionHandler reply: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
                        if response.expectedContentLength >= 0 { reply(.allow) }
                    }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [5, 13])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func tracksSwitchesDirectReturnsAndDeferredCalls() throws {
            let config = try #require(makeConfig(["severity": "error"], "delegate_completion_count"))
            let source = #"""
                import WebKit
                final class Decision: NSObject, WKNavigationDelegate {
                    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                                 decisionHandler reply: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
                        switch action.navigationType {
                        case .linkActivated: reply(.cancel)
                        case .formSubmitted: return
                        default: reply(.allow)
                        }
                    }
                }
                final class Scheduled: NSObject, WKNavigationDelegate {
                    func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse,
                                 decisionHandler reply: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
                        defer { reply(.allow) }
                        if response.canShowMIMEType { reply(.cancel) }
                    }
                }
                final class ReturnReply: NSObject, WKNavigationDelegate {
                    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                                 decisionHandler reply: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
                        return reply(.allow)
                    }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [7, 16])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func keepsExclusivePathsAsynchronousOwnershipAndTerminatingCalls() throws {
            let config = try #require(makeConfig(["severity": "error"], "delegate_completion_count"))
            let source = #"""
                import WebKit
                final class Exclusive: NSObject, WKNavigationDelegate {
                    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                                 decisionHandler reply: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
                        let download = action.shouldPerformDownload
                        if download { reply(.cancel) }
                        if !download { reply(.allow) }
                        print("done")
                    }
                }
                final class AsyncAnswer: NSObject, WKNavigationDelegate {
                    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                                 decisionHandler reply: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
                        Task { @MainActor in reply(.allow) }
                    }
                }
                final class Stops: NSObject, WKNavigationDelegate {
                    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                                 decisionHandler reply: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
                        guard action.shouldPerformDownload else { fatalError("unavailable") }
                        reply(.cancel)
                    }
                }
                final class Counted: NSObject, WKNavigationDelegate {
                    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                                 decisionHandler reply: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
                        defer { print("sent"); reply(.allow) }
                        print("ready")
                    }
                }
                final class BoolSwitch: NSObject, WKNavigationDelegate {
                    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                                 decisionHandler reply: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
                        let flag = action.shouldPerformDownload
                        switch flag {
                        case true: reply(.download)
                        case false: reply(.allow)
                        }
                    }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func leavesMultishotCallbacksUnknownTransfersAndLoopsAlone() throws {
            let config = try #require(makeConfig(["severity": "error"], "delegate_completion_count"))
            let source = #"""
                import Foundation
                struct Progress {
                    func urlSession(_ count: Int, completionHandler reply: (Int) -> Void) {
                        reply(count)
                        reply(count + 1)
                    }
                }
                final class Alias: NSObject, URLSessionDataDelegate {
                    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                              completionHandler reply: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
                        let answer = reply
                        answer(.allow)
                    }
                }
                final class Iteration: NSObject, URLSessionDataDelegate {
                    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                              completionHandler reply: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
                        for _ in 0..<response.expectedContentLength { reply(.allow) }
                    }
                }
                final class Constant: NSObject, URLSessionDataDelegate {
                    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                              completionHandler reply: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
                        let yes = true
                        if yes { reply(.allow) }
                    }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func tracksExplicitBranchSpecificTransfers() throws {
            let config = try #require(makeConfig(["severity": "error"], "delegate_completion_count"))
            let source = #"""
                import WebKit
                final class Transfer: NSObject, WKNavigationDelegate {
                    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                                 decisionHandler reply: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
                        if action.shouldPerformDownload {
                            Task { @MainActor in reply(.download) }
                            return
                        }
                        return
                    }
                }
                final class Limit: NSObject, WKNavigationDelegate {
                    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                                 decisionHandler reply: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
                        guard action.shouldPerformDownload else { reply(.cancel); return }
                        if action.request.url != nil { reply(.allow) }
                        if action.request.url == nil { reply(.cancel) }
                    }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [9])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func checksPreferencesAndDelayedRequestWitnesses() throws {
            let config = try #require(makeConfig(["severity": "error"], "delegate_completion_count"))
            let source = #"""
                import Foundation
                import WebKit
                final class Request: NSObject, URLSessionTaskDelegate {
                    func urlSession(_: URLSession, task: URLSessionTask, willBeginDelayedRequest request: URLRequest,
                                    completionHandler done: @escaping @Sendable
                                        (URLSession.DelayedRequestDisposition, URLRequest?) -> Void) {
                        done(.continueLoading, nil)
                        done(.cancel, nil)
                    }
                }
                final class Preferences: NSObject, WKNavigationDelegate {
                    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                                 preferences: WKWebpagePreferences, decisionHandler done: @escaping @MainActor
                                    (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
                        return
                    }
                }
                final class Compound: NSObject, WKNavigationDelegate {
                    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                                 decisionHandler reply: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
                        let never = false && action.shouldPerformDownload
                        if never { reply(.cancel) }
                        reply(.allow)
                    }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [8, 15])
            #expect(results.allSatisfy { $0.severity == .error })
        }
    #endif
}
