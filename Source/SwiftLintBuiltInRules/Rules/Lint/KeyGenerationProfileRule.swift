import SwiftLintCore
import SwiftSyntax

struct KeyGenerationProfileRule: AnalyzerRule {
    var configuration = KeyGenerationProfileConfiguration()

    static let description = RuleDescription(
        identifier: "key_generation_profile",
        name: "Key Generation Profile",
        description: "Generate new cryptographic keys that meet the configured minimum size for their algorithm",
        rationale: """
            This profile uses separate minima for RSA modulus bits, elliptic curve size and symmetric key bits.
            The defaults are 2048, 256 and 128 bits respectively. Set a minimum to zero to disable that family.
            The analyzer checks explicit Apple Security generation parameters and CryptoKit random symmetric
            and NIST curve key initializers. Importing, verifying or decrypting legacy material has a separate
            compatibility policy. Select a size supported by the algorithm and the application's protocol.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import CryptoKit
            func make() { _ = SymmetricKey(size: .bits256) }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import CryptoKit
            func make() { _ = ↓SymmetricKey(size: .init(bitCount: 64)) }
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
        let sizes = GeneratedKeySize(symbols: symbols, constants: visitor.constants,
                                     types: SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments))
        return visitor.calls.compactMap { call in
            guard let (family, bits) = sizes.generation(call) else { return nil }
            let minimum = switch family {
            case .ellipticCurve: configuration.minimumECBits
            case .rsa: configuration.minimumRSABits
            case .symmetric: configuration.minimumSymmetricBits
            }
            guard bits < minimum else { return nil }
            let reason = "Requested \(family.rawValue) key size: \(bits) bits (profile minimum: \(minimum))"
            let location = Location(file: file, position: call.calledExpression.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private extension KeyGenerationProfileRule {
    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var calls = [FunctionCallExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            let name = node.calledExpression.lastToken(viewMode: .sourceAccurate)?.text
            let label = node.arguments.first?.label?.text
            if name == "SecKeyCreateRandomKey" || name == "SecKeyGeneratePair" || name == "PrivateKey" ||
                label == "size" || label == "compactRepresentable" ||
                (name == "init" && node.calledExpression.as(MemberAccessExprSyntax.self)?.base?
                    .lastToken(viewMode: .sourceAccurate)?.text == "PrivateKey") {
                calls.append(node)
            }
            return .visitChildren
        }
    }
}
