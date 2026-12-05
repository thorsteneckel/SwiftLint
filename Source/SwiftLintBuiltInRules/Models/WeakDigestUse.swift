import SwiftSyntax

struct WeakDigestUse {
    let call: FunctionCallExprSyntax
    let returnedThroughBinding: Bool

    func reason(choices: AppleCryptoChoice, purpose: CryptoProtectionContext.Purpose) -> String? {
        guard purpose != .compatibility, let usr = choices.symbols.identifier(of: call.calledExpression)
        else { return nil }
        if usr == "c:@F@SecKeyCreateSignature", let algorithm = call.arguments.dropFirst().first,
           let selection = choices.identifier(algorithm.expression), Self.sha1Signatures.contains(selection) {
            return "This new signature uses SHA-1. Choose a protocol-approved signature algorithm"
        }
        let type = choices.types[call]
        if usr.hasPrefix("s:9CryptoKit4HMACV18authenticationCode") || usr.hasPrefix("s:9CryptoKit4HMACV8finalize") {
            guard isDirectlyReturned || purpose == .creation,
                  let digest = Self.digests.first(where: {
                      type == "CryptoKit.HashedAuthenticationCode<CryptoKit.Insecure.\($0)>"
                  })
            else { return nil }
            return "Choose a protocol-approved MAC for new tags. This HMAC uses " + Self.displayName(digest)
        }
        guard purpose == .creation else { return nil }
        if isDirectlyReturned, usr.hasPrefix("s:9CryptoKit12HashFunctionPAAE4hash") ||
            (usr.hasPrefix("s:9CryptoKit8InsecureO") && usr.contains("8finalize")),
            let digest = Self.digests.first(where: { type == "CryptoKit.Insecure." + $0 + "Digest" }) {
            return Self.integrityReason(digest)
        }
        return commonCryptoReason(usr, choices: choices)
    }

    private func commonCryptoReason(_ usr: String, choices: AppleCryptoChoice) -> String? {
        switch usr {
        case "c:@F@CC_MD5", "c:@F@CC_MD5_Final": return Self.integrityReason("MD5")
        case "c:@F@CC_SHA1", "c:@F@CC_SHA1_Final": return Self.integrityReason("SHA1")
        case "c:@F@CCHmac", "c:@F@CCHmacInit":
            let arguments = usr == "c:@F@CCHmac" ? call.arguments[...] : call.arguments.dropFirst()
            guard let first = arguments.first, let selected = choices.identifier(first.expression),
                  let digest = Self.digests.first(where: { selected == "c:@Ea@kCCHmacAlgSHA1@kCCHmacAlg" + $0 })
            else { return nil }
            return "Choose a protocol-approved MAC for new tags. This HMAC uses " + Self.displayName(digest)
        default: return nil
        }
    }

    private var isDirectlyReturned: Bool {
        if returnedThroughBinding {
            return true
        }
        if let statement = call.parent?.as(ReturnStmtSyntax.self) {
            return Self.returnsFromRoutine(statement)
        }
        guard let item = call.parent?.as(CodeBlockItemSyntax.self),
              let list = item.parent?.as(CodeBlockItemListSyntax.self), list.count == 1,
              let owner = list.parent?.as(CodeBlockSyntax.self)?.parent else { return false }
        return owner.is(FunctionDeclSyntax.self) || owner.is(AccessorDeclSyntax.self)
    }

    static func returnsFromRoutine(_ statement: ReturnStmtSyntax) -> Bool {
        var ancestor = statement.parent
        while let node = ancestor {
            if node.is(ClosureExprSyntax.self) {
                return false
            }
            if node.is(FunctionDeclSyntax.self) || node.is(AccessorDeclSyntax.self) {
                return true
            }
            ancestor = node.parent
        }
        return false
    }

    private static func displayName(_ name: String) -> String { name == "SHA1" ? "SHA-1" : name }

    private static func integrityReason(_ digest: String) -> String {
        "Review " + displayName(digest) + " for integrity records. Message authentication requires a MAC or signature"
    }

    private static let digests = ["MD5", "SHA1"]
    private static let sha1Signatures = Set([
        "RSASignatureDigestPKCS1v15",
        "RSASignatureMessagePKCS1v15",
        "RSASignatureDigestPSS",
        "RSASignatureMessagePSS",
        "ECDSASignatureDigestX962",
        "ECDSASignatureMessageX962",
        "ECDSASignatureDigestRFC4754",
        "ECDSASignatureMessageRFC4754",
    ].map { "c:@kSecKeyAlgorithm" + $0 + "SHA1" })
}
