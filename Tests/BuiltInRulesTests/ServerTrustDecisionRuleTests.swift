#if canImport(Darwin)
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ServerTrustDecisionRuleTests {
    @Test
    func distinguishesReviewedHelperFromDirectSystemEvaluation() throws {
        let source = #"""
            import Foundation
            import Security
            func validateLocally(_ candidate: SecTrust) -> Bool { SecTrustEvaluateWithError(candidate, nil) }
            final class Delegate: NSObject, URLSessionDelegate {
                func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                                completionHandler reply: @escaping
                                    (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
                    guard let trust = challenge.protectionSpace.serverTrust, validateLocally(trust) else {
                        reply(.cancelAuthenticationChallenge, nil)
                        return
                    }
                    let credential = URLCredential(trust: trust)
                    reply(.useCredential, credential)
                }
            }
            """#
        let config = try #require(makeConfig(["severity": "error"], "server_trust_decision"))
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [13])
        #expect(findings.allSatisfy { $0.severity == .error && $0.reason.hasPrefix("Review") })

        let registered = try #require(makeConfig([
            "trusted_validator_usrs": ["s:4main15validateLocallyySbSo11SecTrustRefaF"],
        ], "server_trust_decision"))
        #expect(violations(Example(code: source), config: registered, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func recognizesSystemEvaluationOnTaskLevelAndPreservesOrdinaryDefaultHandling() throws {
        let source = #"""
            import Foundation
            import Security
            final class Delegate: NSObject, URLSessionTaskDelegate {
                func urlSession(_ session: URLSession, task: URLSessionTask,
                                didReceive challenge: URLAuthenticationChallenge,
                                completionHandler reply: @escaping
                                    (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
                    guard let trust = challenge.protectionSpace.serverTrust else {
                        reply(.performDefaultHandling, nil)
                        return
                    }
                    let alias = trust
                    if !SecTrustEvaluateWithError(alias, nil) {
                        reply(.cancelAuthenticationChallenge, nil)
                        return
                    }
                    reply(.useCredential, URLCredential(trust: trust))
                }
            }
            """#
        let config = try #require(makeConfig([:], "server_trust_decision"))
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func reviewsUnknownBooleanHelperOnAnAsyncDelegateReturn() throws {
        let source = #"""
            import Foundation
            import Security
            func check(_ input: SecTrust) -> Bool { SecTrustEvaluateWithError(input, nil) }
            final class Delegate: NSObject, URLSessionDelegate {
                func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge)
                    async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
                    guard let trust = challenge.protectionSpace.serverTrust, check(trust) else {
                        return (.performDefaultHandling, nil)
                    }
                    return (.useCredential, URLCredential(trust: trust))
                }
            }
            """#
        let config = try #require(makeConfig([:], "server_trust_decision"))
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true)
            .compactMap(\.location.line) == [10])
    }

    @Test
    func rejectsNonSymbolEntriesInTheTrustPolicy() {
        #expect(makeConfig(["trusted_validator_usrs": ["validate"]], "server_trust_decision") == nil)
    }
}
#endif
