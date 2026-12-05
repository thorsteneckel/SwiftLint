import Foundation

/// A binary, octal or hexadecimal spelling that fits a standard integer type on the analyzed target.
struct RadixIntegerLiteral {
    let source: String

    init?(text: String, radix: Int, type: String, compilerArguments: [String]) {
        let prefix: String
        let bitsPerDigit: Int
        switch radix {
        case 2: (prefix, bitsPerDigit) = ("0b", 1)
        case 8: (prefix, bitsPerDigit) = ("0o", 3)
        case 16: (prefix, bitsPerDigit) = ("0x", 4)
        default: return nil
        }
        let signed = type.hasPrefix("Int")
        let base = signed ? "Int" : "UInt"
        guard type.hasPrefix(base) else { return nil }
        let size = type.dropFirst(base.count)
        let width = size.isEmpty ? Self.wordWidth(compilerArguments) : Int(size)
        guard let width, [8, 16, 32, 64, 128].contains(width) else { return nil }

        let negative = text.utf8.first == 45
        let unsignedText = text.utf8.dropFirst(negative || text.utf8.first == 43 ? 1 : 0)
        guard !unsignedText.isEmpty, signed || !negative,
              unsignedText.allSatisfy({ Self.digit($0) < radix }) else { return nil }
        let digits = unsignedText.drop(while: { $0 == 48 })
        guard let leading = digits.first else {
            source = prefix + "0"
            return
        }
        let first = Self.digit(leading)
        let needed = Int.bitWidth - first.leadingZeroBitCount + (digits.count - 1) * bitsPerDigit
        let minimum = signed && negative && needed == width && first.nonzeroBitCount == 1 &&
            digits.dropFirst().allSatisfy { $0 == 48 }
        guard needed <= width - (signed ? 1 : 0) || minimum,
              let spelling = String(bytes: digits, encoding: .utf8) else { return nil }
        source = (negative ? "-" : "") + prefix + spelling
    }

    private static func digit(_ byte: UInt8) -> Int {
        switch byte {
        case 48...57: Int(byte - 48)
        case 65...70: Int(byte - 55)
        case 97...102: Int(byte - 87)
        default: 16
        }
    }

    private static func wordWidth(_ arguments: [String]) -> Int? {
        guard let index = arguments.lastIndex(of: "-target") else { return Int.bitWidth }
        guard index + 1 < arguments.count,
              let arch = arguments[index + 1].split(separator: "-").first else { return nil }
        switch arch {
        case "arm64", "arm64e", "aarch64", "x86_64", "x86_64h", "riscv64", "s390x", "powerpc64le": return 64
        case "arm64_32", "i386", "i686", "armv6", "armv7", "armv7s", "armv7k", "wasm32": return 32
        default: return nil
        }
    }
}
