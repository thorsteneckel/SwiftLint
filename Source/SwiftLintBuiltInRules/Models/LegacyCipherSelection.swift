import SwiftLintCore
import SwiftSyntax

/// Classifies a statically selected encryption algorithm and mode in the Apple SDK.
struct LegacyCipherSelection {
    let choices: AppleCryptoChoice

    func reason(for call: FunctionCallExprSyntax, purpose: CryptoProtectionContext.Purpose) -> String? {
        guard purpose != .compatibility, let usr = choices.symbols.identifier(of: call.calledExpression),
              let first = call.arguments.first?.expression else { return nil }
        if usr == "c:@F@SecKeyCreateEncryptedData" {
            return rsaReason(call, purpose: purpose)
        }
        guard choices.identifier(first) == "c:@Ea@kCCEncrypt@kCCEncrypt" else { return nil }
        let parameters = Array(call.arguments.map(\.expression).prefix(3))
        guard parameters.count == 3 else { return nil }
        let explicitMode = usr == "c:@F@CCCryptorCreateWithMode"
        guard explicitMode || ["c:@F@CCCrypt", "c:@F@CCCryptorCreate", "c:@F@CCCryptorCreateFromData"].contains(usr),
              let algorithm = choices.identifier(parameters[explicitMode ? 2 : 1]),
              let name = Self.algorithms[algorithm] else { return nil }
        if name != "AES" {
            return "This encryption uses " + name + ". Choose a protocol-approved cipher for new data"
        }
        let mode = explicitMode
            ? choices.identifier(parameters[1]).flatMap { Self.modes[$0] }
            : optionMode(parameters[2])
        guard let mode else { return nil }
        if mode == "ECB" {
            return "This encryption selects AES-ECB. Choose a protocol-approved authenticated construction for new data"
        }
        guard purpose == .creation else { return nil }
        return "AES-" + mode + " provides no authentication tag for this configured writer. Review its envelope format"
    }

    private func rsaReason(_ call: FunctionCallExprSyntax, purpose: CryptoProtectionContext.Purpose) -> String? {
        guard purpose == .creation, let algorithm = call.arguments.dropFirst().first?.expression,
              let selected = choices.identifier(algorithm) else { return nil }
        let padding: String
        switch selected {
        case "c:@kSecKeyAlgorithmRSAEncryptionRaw": padding = "raw RSA"
        case "c:@kSecKeyAlgorithmRSAEncryptionPKCS1": padding = "RSA PKCS#1 v1.5 encryption"
        default: return nil
        }
        return "Review " + padding + " in this new envelope and select a protocol-approved authenticated construction"
    }

    private func optionMode(_ options: ExprSyntax) -> String? {
        var pending = [options]
        var seen = Set<SyntaxIdentifier>()
        var ecb = false
        while let next = pending.popLast() {
            guard let value = choices.underlying(next) else { return nil }
            guard seen.insert(value.id).inserted else { continue }
            if let union = value.as(InfixOperatorExprSyntax.self),
               let usr = choices.symbols.identifier(of: union.operator), Self.bitwiseUnions.contains(usr) {
                pending.append(contentsOf: [union.leftOperand, union.rightOperand])
            } else if let paren = value.as(TupleExprSyntax.self), let only = paren.elements.onlyElement,
                      only.label == nil {
                pending.append(only.expression)
            } else if value.as(IntegerLiteralExprSyntax.self)?.literal.text == "0",
                      ["Swift.Int", "Swift.UInt32"].contains(choices.types[value]) {
                continue
            } else {
                switch choices.identifier(value) {
                case "c:@Ea@kCCOptionPKCS7Padding@kCCOptionECBMode": ecb = true
                case "c:@Ea@kCCOptionPKCS7Padding@kCCOptionPKCS7Padding": continue
                default: return nil
                }
            }
        }
        return ecb ? "ECB" : "CBC"
    }

    private static let bitwiseUnions = ["s:Si1ooiyS2i_SitFZ", "s:s6UInt32V1ooiyA2B_ABtFZ"]
    private static let algorithms = Dictionary(uniqueKeysWithValues:
        ["AES128", "AES", "DES", "3DES", "CAST", "RC2", "RC4", "Blowfish"].map {
            ("c:@Ea@kCCAlgorithmAES128@kCCAlgorithm" + $0, $0 == "AES128" ? "AES" : $0)
        }
    )
    private static let modes = Dictionary(uniqueKeysWithValues: ["ECB", "CBC", "CFB", "CFB8", "CTR", "OFB"].map {
        ("c:@Ea@kCCModeECB@kCCMode" + $0, $0)
    })
}
