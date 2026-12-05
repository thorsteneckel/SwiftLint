import SwiftLintCore
import SwiftSyntax

struct WeakProtectionDigestRule: AnalyzerRule {
    var configuration = WeakProtectionDigestConfiguration()

    static let description = RuleDescription(
        identifier: "weak_protection_digest",
        name: "Weak Protection Digest",
        description: "Use a protocol-approved digest for new signatures, authentication codes and integrity records",
        rationale: """
            Apple Security and CryptoKit distinguish creation from verification. Review a new SHA-1 signature
            or a returned HMAC made with MD5 or SHA-1. Configure integrity_creation_usrs for routines that
            create integrity records using raw CryptoKit digests or CommonCrypto primitives. List historical
            protocol routines in compatibility_usrs to retain their wire format. An unkeyed hash alone cannot
            authenticate a message. Choose the appropriate signature, MAC or integrity algorithm for the protocol.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import CryptoKit
            import Foundation
            func checksum(_ data: Data) -> Insecure.MD5.Digest { Insecure.MD5.hash(data: data) }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import CryptoKit
            import Foundation
            func tag(_ data: Data, _ key: SymmetricKey) -> HashedAuthenticationCode<Insecure.SHA1> {
                ↓HMAC<Insecure.SHA1>.authenticationCode(for: data, using: key)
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
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard !visitor.calls.isEmpty else { return [] }
        let symbols = AppleCryptoSymbols(path: path, arguments: compilerArguments)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let choices = AppleCryptoChoice(symbols: symbols, constants: visitor.constants, types: types)
        let outputs = visitor.returnedReferences.compactMap { reference -> AbsolutePosition? in
            var seen = Set<Int>()
            return visitor.constants.value(of: reference, in: path, arguments: compilerArguments, visited: &seen)?
                .as(FunctionCallExprSyntax.self)?.positionAfterSkippingLeadingTrivia
        }
        let returnedPositions = Set(outputs)
        let context = CryptoProtectionContext(symbols: symbols, creation: configuration.integrityCreationUSRs,
                                              compatibility: configuration.compatibilityUSRs)
        return visitor.calls.compactMap { call in
            let use = WeakDigestUse(call: call, returnedThroughBinding: returnedPositions.contains(
                call.positionAfterSkippingLeadingTrivia
            ))
            guard let reason = use.reason(choices: choices, purpose: context.purpose(of: call))
            else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: call.positionAfterSkippingLeadingTrivia),
                                  reason: reason)
        }
    }
}

private extension WeakProtectionDigestRule {
    final class Visitor: SyntaxVisitor {
        var calls = [FunctionCallExprSyntax]()
        var returnedReferences = [ExprSyntax]()
        private static let candidateNames: Set<String> = [
            "SecKeyCreateSignature",
            "authenticationCode",
            "finalize",
            "hash",
            "CC_MD5",
            "CC_MD5_Final",
            "CC_SHA1",
            "CC_SHA1_Final",
            "CCHmac",
            "CCHmacInit",
        ]
        var constants = FileLocalConstants()

        override func visitPost(_ node: ReturnStmtSyntax) {
            if let expr = node.expression, expr.is(DeclReferenceExprSyntax.self),
               WeakDigestUse.returnsFromRoutine(node) {
                returnedReferences.append(expr)
            }
        }

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if let name = node.calledExpression.lastToken(viewMode: .sourceAccurate)?.text,
               Self.candidateNames.contains(name) {
                calls.append(node)
            }
            return .visitChildren
        }
    }
}
