import SwiftLintCore
import SwiftSyntax

struct LegacyEncryptionChoiceRule: AnalyzerRule {
    var configuration = LegacyEncryptionChoiceConfiguration()

    static let description = RuleDescription(
        identifier: "legacy_encryption_choice",
        name: "Legacy Encryption Choice",
        description: "Review legacy cipher and mode selections when encrypting new data",
        rationale: """
            Check CommonCrypto encryption calls for obsolete algorithms or AES in ECB mode. AES-CBC, CFB, CTR and
            OFB can be part of a separately authenticated protocol. Configure unauthenticated_writer_usrs for known
            new formats that lack that protection. These contexts also check raw and PKCS#1 v1.5 RSA encryption.
            Consider an authenticated construction such as CryptoKit AES.GCM or ChaChaPoly for a new format.
            Exempt verified protocol compatibility or block-primitive implementations using compatibility_usrs.
            Changing existing ciphertext formats requires a migration and a protocol decision.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import CommonCrypto
            func read() {
                _ = CCCryptorCreate(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmDES), 0, nil, 0, nil, nil)
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import CommonCrypto
            func write() {
                _ = ↓CCCryptorCreate(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmDES), 0, nil, 0, nil, nil)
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
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard !visitor.calls.isEmpty else { return [] }
        let symbols = AppleCryptoSymbols(path: path, arguments: compilerArguments)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let selection = LegacyCipherSelection(choices: AppleCryptoChoice(symbols: symbols, constants: visitor.constants,
                                                                         types: types))
        let context = CryptoProtectionContext(symbols: symbols, creation: configuration.unauthenticatedWriterUSRs,
                                              compatibility: configuration.compatibilityUSRs)
        return visitor.calls.compactMap { call in
            guard let reason = selection.reason(for: call, purpose: context.purpose(of: call)) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: call.positionAfterSkippingLeadingTrivia),
                                  reason: reason)
        }
    }
}

private extension LegacyEncryptionChoiceRule {
    final class Visitor: SyntaxVisitor {
        var calls = [FunctionCallExprSyntax]()
        var constants = FileLocalConstants()
        private static let names: Set<String> = [
            "CCCrypt",
            "CCCryptorCreate",
            "CCCryptorCreateFromData",
            "CCCryptorCreateWithMode",
            "SecKeyCreateEncryptedData",
        ]

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if let name = node.calledExpression.lastToken(viewMode: .sourceAccurate)?.text, Self.names.contains(name) {
                calls.append(node)
            }
            return .visitChildren
        }
    }
}
