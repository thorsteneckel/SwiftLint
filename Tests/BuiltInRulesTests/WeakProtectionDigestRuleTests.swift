import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct WeakProtectionDigestRuleTests {
    #if os(macOS)
        @Test
        func distinguishesSigningAndTagCreationFromVerification() throws {
            let config = try #require(makeConfig(["severity": "error"], "weak_protection_digest"))
            let source = #"""
                import CryptoKit
                import Foundation
                import Security
                func sign(_ key: SecKey, _ bytes: CFData, _ flag: Bool) {
                    let legacy = SecKeyAlgorithm.rsaSignatureMessagePSSSHA1
                    _ = SecKeyCreateSignature(key, legacy, bytes, nil)
                    _ = SecKeyCreateSignature(key, .ecdsaSignatureDigestX962SHA1, bytes, nil)
                    _ = SecKeyCreateSignature(key, .rsaSignatureMessagePSSSHA256, bytes, nil)
                    _ = SecKeyVerifySignature(key, legacy, bytes, bytes, nil)
                    _ = SecKeyCreateSignature(key, flag ? legacy : .rsaSignatureMessagePSSSHA256, bytes, nil)
                }
                func send(_ bytes: Data, _ key: SymmetricKey) -> HashedAuthenticationCode<Insecure.MD5> {
                    var mac = HMAC<Insecure.MD5>(key: key)
                    mac.update(data: bytes)
                    return mac.finalize()
                }
                func verify(_ bytes: Data, _ tag: Data, _ key: SymmetricKey) -> Bool {
                    HMAC<Insecure.MD5>.isValidAuthenticationCode(tag, authenticating: bytes, using: key)
                }
                func compare(_ bytes: Data, _ tag: Data, _ key: SymmetricKey) -> Bool {
                    Data(HMAC<Insecure.MD5>.authenticationCode(for: bytes, using: key)) == tag
                }
                func makeTag(_ bytes: Data, _ key: SymmetricKey) -> HashedAuthenticationCode<Insecure.SHA1> {
                    let tag = HMAC<Insecure.SHA1>.authenticationCode(for: bytes, using: key)
                    let result = tag
                    return result
                }
                """#
            let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(findings.compactMap(\.location.line).sorted() == [6, 7, 15, 24])
            #expect(findings.allSatisfy { $0.severity == .error })
        }

        @Test
        func limitsBareDigestsAndCommonCryptoToConfiguredWriters() throws {
            let both = "s:4main4both9CryptoKit8InsecureO10SHA1DigestVyF"
            let writers = ["s:4main6writer9CryptoKit8InsecureO9MD5DigestVyF", "s:4main8bufferedyyF", both]
            let config = try #require(makeConfig([
                "integrity_creation_usrs": writers,
                "compatibility_usrs": [both],
            ], "weak_protection_digest"))
            let source = #"""
                import CommonCrypto
                import CryptoKit
                import Foundation
                func writer() -> Insecure.MD5.Digest { Insecure.MD5.hash(data: Data()) }
                func writer(_ bytes: Data) -> Insecure.MD5.Digest { Insecure.MD5.hash(data: bytes) }
                func both() -> Insecure.SHA1.Digest { Insecure.SHA1.hash(data: Data()) }
                func buffered() {
                    let oldTag = CCHmacAlgorithm(kCCHmacAlgMD5)
                    CCHmac(oldTag, nil, 0, nil, 0, nil)
                    _ = CC_SHA1(nil, 0, nil)
                    CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256), nil, 0, nil, 0, nil)
                    let deferred = { _ = CC_SHA1(nil, 0, nil) }
                    _ = deferred
                }
                """#
            let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(findings.compactMap(\.location.line).sorted() == [4, 9, 10])
            #expect(findings.contains { $0.reason.contains("authentication requires") })
        }

        @Test
        func keepsExplicitCompatibilityScopesAndCustomFunctions() throws {
            let legacy = ["compatibility_usrs": ["s:4main6legacyyyF"]]
            let config = try #require(makeConfig(legacy, "weak_protection_digest"))
            let source = #"""
                import Foundation
                import CryptoKit
                import Security
                func legacy() {
                    let sign = { (key: SecKey, bytes: CFData) in
                        SecKeyCreateSignature(key, .rsaSignatureMessagePSSSHA1, bytes, nil)
                    }
                    _ = sign
                }
                enum Peer {
                    static func authenticationCode(for bytes: Data, using key: SymmetricKey) -> Insecure.SHA1.Digest {
                        Insecure.SHA1.hash(data: bytes)
                    }
                }
                func client(_ bytes: Data, _ key: SymmetricKey) -> Insecure.SHA1.Digest {
                    Peer.authenticationCode(for: bytes, using: key)
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }
    #endif

    @Test
    func rejectsInvalidContextIdentifiers() {
        for key in ["integrity_creation_usrs", "compatibility_usrs"] {
            #expect(makeConfig([key: ["function name"]], "weak_protection_digest") == nil)
        }
    }
}
