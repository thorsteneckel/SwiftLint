import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct LegacyEncryptionChoiceRuleTests {
    #if os(macOS)
        @Test
        func distinguishesOperationsAndConstantCipherModeSelections() throws {
            let config = try #require(makeConfig(["severity": "error"], "legacy_encryption_choice"))
            let source = #"""
                import CommonCrypto
                func classify(_ op: CCOperation, _ dynamic: CCOptions) {
                    let encrypt = CCOperation(kCCEncrypt), decrypt = CCOperation(kCCDecrypt)
                    let aes = CCAlgorithm(kCCAlgorithmAES), des = CCAlgorithm(kCCAlgorithm3DES)
                    let mode = CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding)
                    let padded = CCOptions(kCCOptionPKCS7Padding)
                    _ = CCCrypt(encrypt, aes, mode, nil, 0, nil, nil, 0, nil, 0, nil)
                    _ = CCCryptorCreate(encrypt, des, padded, nil, 0, nil, nil)
                    _ = CCCryptorCreateFromData(encrypt, aes, padded | CCOptions(kCCOptionECBMode),
                                                nil, 0, nil, nil, 0, nil, nil)
                    _ = CCCryptorCreateWithMode(encrypt, CCMode(kCCModeECB), aes, 0, nil, nil, 0, nil, 0, 0, 0, nil)
                    _ = CCCryptorCreate(decrypt, des, mode, nil, 0, nil, nil)
                    _ = CCCryptorCreate(op, des, mode, nil, 0, nil, nil)
                    _ = CCCryptorCreate(encrypt, aes, dynamic, nil, 0, nil, nil)
                    _ = CCCryptorCreate(encrypt, aes, padded, nil, 0, nil, nil)
                    _ = CCCryptorCreate(encrypt, aes, 0, nil, 0, nil, nil)
                }
                """#
            let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(findings.compactMap(\.location.line).sorted() == [7, 8, 9, 11])
            #expect(findings.allSatisfy { $0.severity == .error })
            #expect(findings.contains { $0.reason.contains("3DES") })
            #expect(findings.contains { $0.reason.contains("ECB") })
        }

        @Test
        func requiresAnExplicitFormatContractForOtherModesAndRSAEnvelopes() throws {
            let config = try #require(makeConfig([
                "unauthenticated_writer_usrs": ["s:4main5writeyyF", "s:4main6legacyyyF"],
                "compatibility_usrs": ["s:4main6legacyyyF"],
            ], "legacy_encryption_choice"))
            let source = #"""
                import CommonCrypto
                import Foundation
                import Security
                var key: SecKey? { nil }
                func write() {
                    let enc = CCOperation(kCCEncrypt), aes = CCAlgorithm(kCCAlgorithmAES)
                    _ = CCCryptorCreate(enc, aes, 0, nil, 0, nil, nil)
                    _ = CCCryptorCreateWithMode(enc, CCMode(kCCModeCTR), aes, 0, nil, nil, 0, nil, 0, 0, 0, nil)
                    guard let key else { return }
                    let data = Data() as CFData
                    _ = SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, data, nil)
                    _ = SecKeyCreateEncryptedData(key, .rsaEncryptionRaw, data, nil)
                    _ = SecKeyCreateEncryptedData(key, .rsaEncryptionOAEPSHA256, data, nil)
                    _ = SecKeyCreateDecryptedData(key, .rsaEncryptionPKCS1, data, nil)
                }
                func legacy() {
                    _ = CCCryptorCreate(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmRC4), 0, nil, 0, nil, nil)
                }
                """#
            let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(findings.compactMap(\.location.line).sorted() == [7, 8, 11, 12])
        }

        @Test
        func preservesDynamicValuesOverloadedFlagsAndAuthenticatedFormats() throws {
            let config = try #require(makeConfig(nil, "legacy_encryption_choice"))
            let source = #"""
                import CommonCrypto
                import CryptoKit
                import Foundation
                func | (left: UInt32, right: UInt8) -> UInt32 { left }
                func choices(_ op: CCOperation, _ selector: Bool, _ data: Data, _ key: SymmetricKey) throws {
                    let aes = CCAlgorithm(kCCAlgorithmAES)
                    let enc = CCOperation(kCCEncrypt)
                    let algorithm = selector ? aes : CCAlgorithm(kCCAlgorithmDES)
                    let mode = selector ? CCOptions(kCCOptionECBMode) : 0
                    let overloaded = CCOptions(kCCOptionPKCS7Padding) | UInt8(kCCOptionECBMode)
                    _ = CCCryptorCreate(op, aes, mode, nil, 0, nil, nil)
                    _ = CCCryptorCreate(enc, algorithm, 0, nil, 0, nil, nil)
                    _ = CCCryptorCreate(enc, aes, overloaded, nil, 0, nil, nil)
                    _ = try AES.GCM.seal(data, using: key)
                    _ = try ChaChaPoly.seal(data, using: key)
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func recognizesEachLegacyAlgorithmAndNestedOptionAliases() throws {
            let config = try #require(makeConfig(nil, "legacy_encryption_choice"))
            let source = #"""
                import CommonCrypto
                func classify(_ unknown: CCOptions) {
                    let enc = CCOperation(kCCEncrypt)
                    let ecb = CCOptions(kCCOptionECBMode)
                    let padding = CCOptions(kCCOptionPKCS7Padding)
                    let both = ecb | padding
                    _ = CCCryptorCreate(enc, CCAlgorithm(kCCAlgorithmDES), 0, nil, 0, nil, nil)
                    _ = CCCryptorCreate(enc, CCAlgorithm(kCCAlgorithm3DES), 0, nil, 0, nil, nil)
                    _ = CCCryptorCreate(enc, CCAlgorithm(kCCAlgorithmRC2), 0, nil, 0, nil, nil)
                    _ = CCCryptorCreate(enc, CCAlgorithm(kCCAlgorithmRC4), 0, nil, 0, nil, nil)
                    _ = CCCryptorCreate(enc, CCAlgorithm(kCCAlgorithmCAST), 0, nil, 0, nil, nil)
                    _ = CCCryptorCreate(enc, CCAlgorithm(kCCAlgorithmBlowfish), 0, nil, 0, nil, nil)
                    _ = CCCryptorCreate(enc, CCAlgorithm(kCCAlgorithmAES), (both | both), nil, 0, nil, nil)
                    _ = CCCryptorCreate(enc, CCAlgorithm(kCCAlgorithmAES), ecb ^ padding, nil, 0, nil, nil)
                    _ = CCCryptorCreate(enc, CCAlgorithm(kCCAlgorithmAES), unknown | padding, nil, 0, nil, nil)
                }
                """#
            let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(findings.compactMap(\.location.line).sorted() == [7, 8, 9, 10, 11, 12, 13])
        }
    #endif

    @Test
    func rejectsInvalidContextIdentifiers() {
        for key in ["unauthenticated_writer_usrs", "compatibility_usrs"] {
            #expect(makeConfig([key: ["write"]], "legacy_encryption_choice") == nil)
        }
    }
}
