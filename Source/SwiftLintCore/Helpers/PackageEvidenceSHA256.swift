import Foundation

#if canImport(CommonCrypto)
    import CommonCrypto
#elseif canImport(CryptoSwift)
    import CryptoSwift
#endif

/// SHA-256 for bounded package evidence bytes.
package enum PackageEvidenceSHA256 {
    package static func hex(_ data: Data) -> String? {
        #if canImport(CommonCrypto)
            guard data.count <= Int(UInt32.max) else { return nil }
            var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
            data.withUnsafeBytes { bytes in
                _ = CC_SHA256(bytes.baseAddress, CC_LONG(bytes.count), &digest)
            }
            return digest.map { String(format: "%02x", $0) }.joined()
        #elseif canImport(CryptoSwift)
            return data.sha256().toHexString()
        #else
            return nil
        #endif
    }
}
