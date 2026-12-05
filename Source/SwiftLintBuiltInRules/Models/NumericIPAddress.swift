import Foundation

/// A strict dotted-decimal IPv4 address or colon-separated IPv6 address, in network byte order.
struct NumericIPAddress: Hashable {
    let bytes: [UInt8]

    init?(_ text: String) {
        if let bytes = Self.ipv4(Substring(text)) {
            self.bytes = bytes
            return
        }
        let sides = text.components(separatedBy: "::")
        guard sides.count <= 2, let left = Self.words(sides[0], allowIPv4: sides.count == 1) else { return nil }
        if sides.count == 1 {
            guard left.count == 16 else { return nil }
            bytes = left
        } else {
            guard let right = Self.words(sides[1], allowIPv4: true), left.count + right.count < 16 else { return nil }
            bytes = left + Array(repeating: 0, count: 16 - left.count - right.count) + right
        }
    }

    var isLoopback: Bool {
        if bytes.count == 4 {
            return bytes[0] == 127
        }
        if bytes.dropLast().allSatisfy({ $0 == 0 }), bytes.last == 1 {
            return true
        }
        return bytes.prefix(10).allSatisfy { $0 == 0 } && bytes[10...12] == [255, 255, 127]
    }

    var isUnspecified: Bool { bytes.allSatisfy { $0 == 0 } }

    private static func ipv4(_ text: Substring) -> [UInt8]? {
        let octets = text.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return nil }
        var result = [UInt8]()
        for octet in octets {
            guard (1...3).contains(octet.utf8.count), octet.count == 1 || octet.first != "0",
                  octet.utf8.allSatisfy({ (48...57).contains($0) }), let byte = UInt8(octet) else { return nil }
            result.append(byte)
        }
        return result
    }

    private static func words(_ text: String, allowIPv4: Bool) -> [UInt8]? {
        guard !text.isEmpty else { return [] }
        let words = text.split(separator: ":", omittingEmptySubsequences: false)
        var bytes = [UInt8]()
        for (index, word) in words.enumerated() {
            if allowIPv4, index == words.count - 1, let tail = ipv4(word) {
                bytes.append(contentsOf: tail)
            } else {
                guard (1...4).contains(word.utf8.count), word.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                      let value = UInt16(word, radix: 16) else { return nil }
                bytes.append(UInt8(value >> 8))
                bytes.append(UInt8(truncatingIfNeeded: value))
            }
        }
        return bytes
    }
}
