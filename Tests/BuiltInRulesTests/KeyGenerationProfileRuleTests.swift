import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct KeyGenerationProfileRuleTests {
    #if os(macOS)
        @Test
        func checksSeparateGenerationProfilesAndExactBoundaries() throws {
            let config = try #require(makeConfig([
                "severity": "error",
                "minimum_rsa_bits": 3072,
                "minimum_ec_bits": 384,
                "minimum_symmetric_bits": 192,
            ], "key_generation_profile"))
            let source = #"""
                import Foundation
                import Security
                import CryptoKit
                func generation() {
                    let bits = 0x800
                    let keyType = kSecAttrKeyType
                    let attributes: [String: Any] = [keyType as String: kSecAttrKeyTypeRSA,
                        kSecAttrKeySizeInBits as String: bits,
                        kSecPrivateKeyAttrs as String: [kSecAttrIsPermanent as String: false]]
                    _ = SecKeyCreateRandomKey(attributes as CFDictionary, nil)
                    _ = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA,
                                               kSecAttrKeySizeInBits: "3072"] as CFDictionary, nil)
                    _ = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
                                               kSecAttrKeySizeInBits: "256"] as CFDictionary, nil)
                    let size = SymmetricKeySize.bits128
                    _ = SymmetricKey(size: size)
                    _ = CryptoKit.SymmetricKey.init(size: .init(bitCount: 0b1000_0000))
                    _ = SymmetricKey(size: .bits192)
                    _ = P256.Signing.PrivateKey()
                    _ = P256.KeyAgreement.PrivateKey(compactRepresentable: false)
                    _ = P384.Signing.PrivateKey()
                    _ = P521.KeyAgreement.PrivateKey()
                }
                func runtime(_ condition: Bool) {
                    _ = SymmetricKey(size: condition ? .bits256 : .bits128)
                }
                """#
            let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(findings.compactMap(\.location.line).sorted() == [10, 13, 16, 17, 19, 20])
            #expect(findings.allSatisfy { $0.severity == .error })
            #expect(findings.contains { $0.reason.contains("3072") && $0.reason.contains("RSA") })
        }

        @Test
        func leavesImportsRuntimeParametersAndAmbiguousAttributesAlone() throws {
            let config = try #require(makeConfig(nil, "key_generation_profile"))
            let source = #"""
                import Foundation
                import Security
                import CryptoKit
                func existing(_ bytes: Data, _ attributes: CFDictionary, _ bits: Int, _ flag: Bool) throws {
                    _ = SymmetricKey(data: bytes)
                    _ = try P256.Signing.PrivateKey(rawRepresentation: bytes)
                    _ = SecKeyCreateWithData(bytes as CFData, attributes, nil)
                    _ = SecKeyCreateRandomKey(attributes, nil)
                    _ = SymmetricKey(size: .init(bitCount: bits))
                    let algorithm = flag ? kSecAttrKeyTypeECSECPrimeRandom : kSecAttrKeyTypeRSA
                    let conditional = [kSecAttrKeyType: algorithm, kSecAttrKeySizeInBits: 128] as CFDictionary
                    _ = SecKeyCreateRandomKey(conditional, nil)
                    let unknown = [kSecAttrKeySizeInBits: 256]
                    _ = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 1024,
                                               kSecPrivateKeyAttrs: unknown] as CFDictionary, nil)
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func leavesCustomAPIsAndDisabledFamiliesAlone() throws {
            let config = try #require(makeConfig(["minimum_symmetric_bits": 0], "key_generation_profile"))
            let source = #"""
                import Foundation
                import Security
                import CryptoKit
                struct SymmetricKey { init(size: CryptoKit.SymmetricKeySize) {} }
                func SecKeyCreateRandomKey(_ attributes: CFDictionary, _ error: Int?) -> Int { 0 }
                func create() {
                    _ = SymmetricKey(size: .init(bitCount: 64))
                    _ = CryptoKit.SymmetricKey(size: .init(bitCount: 64))
                    _ = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA,
                                               kSecAttrKeySizeInBits: 512] as CFDictionary, nil as Int?)
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func distinguishesLegacyGenerationFromImportAndLocalLookalikes() throws {
            let config = try #require(makeConfig(nil, "key_generation_profile"))
            let source = #"""
                import Foundation
                import Security
                import CryptoKit
                @available(macOS, deprecated: 10.15)
                func oldGenerator() {
                    let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA,
                                      kSecAttrKeySizeInBits: 0x400] as CFDictionary
                    _ = SecKeyGeneratePair(attributes, nil, nil)
                }
                struct LocalKey { init(size: CryptoKit.SymmetricKeySize) {} }
                func filtered() {
                    let kSecAttrKeyTypeRSA = "other"
                    _ = LocalKey(size: .init(bitCount: 64))
                    let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA,
                                      kSecAttrKeySizeInBits: 256] as CFDictionary
                    _ = SecKeyCreateRandomKey(attributes, nil)
                    _ = CryptoKit.SymmetricKey(size: .bits128)
                }
                """#
            let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(findings.compactMap(\.location.line) == [8])
        }
    #endif

    @Test
    func rejectsNegativeProfileValues() {
        for key in ["minimum_rsa_bits", "minimum_ec_bits", "minimum_symmetric_bits"] {
            #expect(makeConfig([key: -1], "key_generation_profile") == nil)
        }
    }
}
