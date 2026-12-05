import Foundation
import SwiftParser
import SwiftSyntax

/// Reads explicit size and algorithm choices at an SDK key-generation call.
struct GeneratedKeySize {
    enum Family: String {
        case ellipticCurve = "elliptic-curve"
        case rsa = "RSA"
        case symmetric
    }

    let symbols: AppleCryptoSymbols
    let constants: FileLocalConstants
    let types: SourceKitExpressionTypes

    func generation(_ call: FunctionCallExprSyntax) -> (Family, Int)? {
        guard let usr = symbols.identifier(of: call.calledExpression, selectingConstructor: true) else { return nil }
        if let bits = Self.curveGenerators[usr] {
            return (.ellipticCurve, bits)
        }
        guard let first = call.arguments.first?.expression else { return nil }
        switch usr {
        case "c:@F@SecKeyCreateRandomKey", "c:@F@SecKeyGeneratePair":
            return security(first)
        case "s:9CryptoKit12SymmetricKeyV4sizeAcA0cD4SizeV_tcfc":
            guard let size = symmetricSize(first) else { return nil }
            return (.symmetric, size)
        default:
            return nil
        }
    }

    private func security(_ parameters: ExprSyntax) -> (Family, Int)? {
        guard let dictionary = value(parameters, castTo: "CoreFoundation.CFDictionary")?.as(DictionaryExprSyntax.self),
              types[dictionary]?.hasPrefix("Swift.Dictionary<") == true,
              let entries = dictionary.content.as(DictionaryElementListSyntax.self) else { return nil }
        var attributes = [String: ExprSyntax]()
        for entry in entries {
            guard let key = constant(entry.key), attributes.updateValue(entry.value, forKey: key) == nil,
                  accepts(key: key, value: entry.value) else { return nil }
        }
        guard let algorithm = attributes["c:@kSecAttrKeyType"].flatMap(constant),
              let family = Self.securityFamilies[algorithm], let value = attributes["c:@kSecAttrKeySizeInBits"],
              let bits = positiveSize(value, permitsString: true) else { return nil }
        return (family, bits)
    }

    private func accepts(key: String, value: ExprSyntax) -> Bool {
        switch key {
        case "c:@kSecAttrKeyType", "c:@kSecAttrKeySizeInBits": true
        case "c:@kSecPrivateKeyAttrs", "c:@kSecPublicKeyAttrs": onlyMetadata(in: value)
        default: Self.metadataKeys.contains(key)
        }
    }

    private func onlyMetadata(in expression: ExprSyntax) -> Bool {
        guard let dict = value(expression, castTo: "CoreFoundation.CFDictionary")?.as(DictionaryExprSyntax.self),
              types[dict]?.hasPrefix("Swift.Dictionary<") == true,
              let entries = dict.content.as(DictionaryElementListSyntax.self) else { return false }
        return entries.allSatisfy { entry in constant(entry.key).map(Self.metadataKeys.contains) == true }
    }

    private func symmetricSize(_ expression: ExprSyntax) -> Int? {
        guard let size = value(expression), types[size] == "CryptoKit.SymmetricKeySize" else { return nil }
        if let call = size.as(FunctionCallExprSyntax.self),
           symbols.identifier(of: call.calledExpression, selectingConstructor: true) ==
               "s:9CryptoKit16SymmetricKeySizeV8bitCountACSi_tcfc",
           let first = call.arguments.first, let bits = positiveSize(first.expression), bits.isMultiple(of: 8) {
            return bits
        }
        guard size.is(MemberAccessExprSyntax.self), let usr = symbols.identifier(of: size) else { return nil }
        return [128, 192, 256].first { usr == "s:9CryptoKit16SymmetricKeySizeV7bits\($0)ACvpZ" }
    }

    private func positiveSize(_ expression: ExprSyntax, permitsString: Bool = false) -> Int? {
        guard let value = value(expression), let type = types[value] else { return nil }
        if let number = value.signedIntegerLiteralValue, Self.integerTypes.contains(type), number > 0 {
            return Int(exactly: number)
        }
        guard permitsString, type == "Swift.String", let text = value.as(StringLiteralExprSyntax.self)?
            .representedLiteralValue, !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }),
            let bits = Int(text), bits > 0 else { return nil }
        return bits
    }

    private func constant(_ expression: ExprSyntax) -> String? {
        var current = expression
        var visited = Set<Int>()
        while true {
            if let cast = current.as(AsExprSyntax.self), cast.questionOrExclamationMark == nil,
               types[cast] == "Swift.String" {
                current = cast.expression
                continue
            }
            guard current.is(DeclReferenceExprSyntax.self) || current.is(MemberAccessExprSyntax.self)
            else { return nil }
            if let usr = symbols.identifier(of: current), usr.hasPrefix("c:@kSec") {
                return usr
            }
            guard let name = current.as(DeclReferenceExprSyntax.self)?.baseName,
                  let binding = constants.initializer(for: name, in: symbols.path, arguments: symbols.arguments),
                  visited.insert(binding.offset).inserted else { return nil }
            current = binding.expression
        }
    }

    private func value(_ expression: ExprSyntax, castTo type: String? = nil) -> ExprSyntax? {
        var current = expression
        var visited = Set<Int>()
        while let result = constants.value(of: current, in: symbols.path, arguments: symbols.arguments,
                                           visited: &visited) {
            guard let type, let cast = result.as(AsExprSyntax.self), cast.questionOrExclamationMark == nil,
                  types[cast] == type else { return result }
            current = cast.expression
        }
        return nil
    }

    private static let securityFamilies: [String: Family] = [
        "c:@kSecAttrKeyTypeRSA": .rsa,
        "c:@kSecAttrKeyTypeEC": .ellipticCurve,
        "c:@kSecAttrKeyTypeECSECPrimeRandom": .ellipticCurve,
    ]

    private static let metadataKeys: Set<String> = [
        "c:@kSecAttrLabel",
        "c:@kSecAttrApplicationTag",
        "c:@kSecAttrIsPermanent",
        "c:@kSecAttrAccessControl",
        "c:@kSecAttrAccessible",
        "c:@kSecAttrTokenID",
        "c:@kSecAttrSynchronizable",
    ]

    private static let integerTypes = Set(["Int", "UInt"].flatMap { prefix in
        ["", "8", "16", "32", "64"].map { "Swift." + prefix + $0 }
    })

    private static let curveGenerators: [String: Int] = {
        var result = [String: Int]()
        for bits in [256, 384, 521] {
            let prefix = "s:9CryptoKit4P\(bits)O"
            result[prefix + "7SigningO10PrivateKeyV20compactRepresentableAGSb_tcfc"] = bits
            let agreement = prefix + "12KeyAgreementO07PrivateD0V"
            result[agreement + "AGycfc"] = bits
            result[agreement + "20compactRepresentableAGSb_tcfc"] = bits
        }
        return result
    }()
}
