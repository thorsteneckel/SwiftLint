#if os(macOS)
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct WebKitCallbackErrorResultRuleTests {
    @Test
    func resolvesTheNamedCompletionAndErrorAlias() throws {
        let config = try #require(makeConfig(nil, WebKitCallbackErrorResultRule.identifier))
        let file = Example(code: """
            import WebKit
            @MainActor func evaluate(_ view: WKWebView, script: String) async throws -> Any? {
                return try await withCheckedThrowingContinuation { bridge in
                    view.evaluateJavaScript(script, completionHandler: { value, failure in
                        if let problem = failure {
                            bridge.resume(returning: problem)
                        } else {
                            bridge.resume(returning: value)
                        }
                    })
                }
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == 1)
    }
}
#endif
