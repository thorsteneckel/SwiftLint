import SwiftLintCore
import SwiftSyntax

struct ServerTrustDecisionRule: AnalyzerRule {
    var configuration = ServerTrustDecisionConfiguration()

    static let description = RuleDescription(
        identifier: "server_trust_decision",
        name: "Server Trust Decision",
        description: "Evaluate the challenge's server trust before accepting its credential",
        rationale: """
            Default URLSession authentication handling uses the system trust policy. A custom delegate that
            submits a credential built from the challenge's server trust takes responsibility for that decision.
            Require a successful SecTrustEvaluateWithError result for the same trust, or register the compiler
            USR of a reviewed Boolean validator that checks its first argument. Installing custom anchors does
            not evaluate the trust. Unrecognized checks request review. The analyzer follows direct delegate
            completions, explicit async tuple returns, immutable aliases and if/guard paths in session and
            task challenges.

            For `func validateLocally(_ candidate: SecTrust) -> Bool` in module `main`, this `.swiftlint.yml`
            records the exact helper after review has established that it checks `candidate` and returns the
            result. For another target, obtain that declaration's SourceKit USR (`key.usr`).

            ```yaml
            analyzer_rules:
              - server_trust_decision
            server_trust_decision:
              trusted_validator_usrs:
                - 's:4main15validateLocallyySbSo11SecTrustRefaF'
            ```
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            final class Delegate: NSObject, URLSessionDelegate {}
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            import Security
            private func check(_ trust: SecTrust) -> Bool { SecTrustEvaluateWithError(trust, nil) }
            final class Delegate: NSObject, URLSessionDelegate {
                func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                                completionHandler reply: @escaping
                                    (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
                    if let trust = challenge.protectionSpace.serverTrust, check(trust) {
                        ↓reply(.useCredential, URLCredential(trust: trust))
                    } else {
                        reply(.performDefaultHandling, nil)
                    }
                }
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Methods(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let symbols = ServerTrustSymbols(path: path, arguments: compilerArguments, constants: visitor.constants,
                                         trustedValidators: configuration.trustedValidatorUSRs)
        return visitor.methods.flatMap { method -> [StyleViolation] in
            guard let body = method.body, let parameters = symbols.parameters(of: method) else { return [] }
            return ServerTrustFlow(symbols: symbols, challenge: parameters.challenge, reply: parameters.reply)
                .findings(in: body.statements).map { token, review in
                    let reason = review
                        ? "Review the custom trust decision before accepting this server credential"
                        : "Evaluate the server trust before accepting its credential"
                    let location = Location(file: file, position: token.positionAfterSkippingLeadingTrivia)
                    return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                          location: location, reason: reason)
                }
        }
    }

    private final class Methods: SyntaxVisitor {
        var methods = [FunctionDeclSyntax]()
        var constants = FileLocalConstants()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: OptionalBindingConditionSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionDeclSyntax) {
            if node.name.text == "urlSession", node.signature.parameterClause.parameters.contains(where: {
                $0.firstName.text == "didReceive"
            }) {
                methods.append(node)
            }
        }
    }
}
