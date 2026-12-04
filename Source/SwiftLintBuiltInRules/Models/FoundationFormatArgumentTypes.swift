/// Categories used after C variadic argument promotions. Native integer widths depend on the target.
struct FoundationFormatArgumentTypes {
    private enum Value: Equatable {
        case integer(bits: Int?), floating, extendedFloat, object, pointer(String)

        var hasPointerRepresentation: Bool {
            switch self {
            case .pointer, .object: true
            default: false
            }
        }
    }

    private let wordBits: Int?
    private let longBits: Int?
    private let extendedFloatIsDistinct: Bool

    init(compilerArguments: [String]) {
        let target = compilerArguments.lastIndex(of: "-target")
            .flatMap { compilerArguments.dropFirst($0 + 1).first }
        let architecture = target?.split(separator: "-").first
        switch architecture {
        case "arm64", "arm64e", "aarch64", "x86_64", "x86_64h", "riscv64", "powerpc64le", "s390x":
            wordBits = 64
        case "arm64_32", "i386", "i686", "armv7", "armv7s", "armv7k", "armv7em", "wasm32":
            wordBits = 32
        default:
            wordBits = nil
        }
        extendedFloatIsDistinct = ["x86_64", "x86_64h", "i386", "i686"].contains(architecture) &&
            (target?.contains("apple") == true || target?.contains("linux") == true)
        // Foundation implementations and the native Windows printf ABI can disagree on long.
        longBits = target?.contains("windows") == true ? nil : wordBits
    }

    func isIncompatible(_ type: String, with argument: FoundationFormatString.Argument) -> Bool {
        guard let value = category(of: type) else { return false }
        switch argument.conversion {
        case "@": return value != .object
        case "p": return !value.hasPointerRepresentation
        case "s", "S":
            guard case let .pointer(pointee) = value else { return true }
            return argument.conversion == "s" ? !["Swift.Int8", "Swift.UInt8"].contains(pointee) :
                pointee != "Swift.UInt16"
        case "a", "A", "e", "E", "f", "F", "g", "G":
            if argument.length == "L" {
                return value != .extendedFloat && (value != .floating || extendedFloatIsDistinct)
            }
            return value != .floating
        default:
            guard case let .integer(bits) = value else { return true }
            guard let bits, let required = integerWidth(for: argument.length) else { return false }
            return bits != required
        }
    }

    private func integerWidth(for length: String) -> Int? {
        switch length {
        case "ll", "q", "j": 64
        case "l": longBits
        case "t", "z": wordBits
        default: 32
        }
    }

    private func category(of type: String) -> Value? {
        switch type {
        case "Swift.Bool", "Swift.Int8", "Swift.UInt8", "Swift.Int16", "Swift.UInt16", "Swift.Int32", "Swift.UInt32":
            return .integer(bits: 32)
        case "Swift.Int64", "Swift.UInt64": return .integer(bits: 64)
        case "Swift.Int", "Swift.UInt": return .integer(bits: wordBits)
        case "Swift.Float", "Swift.Double", "CoreFoundation.CGFloat", "Foundation.CGFloat": return .floating
        case "Swift.Float80": return .extendedFloat
        case "Swift.String", "Foundation.NSString", "Foundation.NSMutableString", "Foundation.NSNumber",
             "Foundation.NSDecimalNumber", "Foundation.NSDate", "Foundation.NSData", "Foundation.NSURL":
            return .object
        default:
            for prefix in ["Swift.UnsafePointer<", "Swift.UnsafeMutablePointer<"] where type.hasPrefix(prefix) {
                guard type.hasSuffix(">") else { return nil }
                return .pointer(String(type.dropFirst(prefix.count).dropLast()))
            }
            return nil
        }
    }
}
