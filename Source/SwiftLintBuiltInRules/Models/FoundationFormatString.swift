/// The argument slots consumed by a literal Foundation format, including dynamic width and precision.
struct FoundationFormatString {
    struct Argument {
        /// One-based position in the argument list.
        let position: Int
        let conversion: Unicode.Scalar
        let length: String
    }

    let arguments: [Argument]

    init?(_ literal: String) {
        var parser = Parser(input: literal.unicodeScalars[...])
        guard !literal.unicodeScalars.contains("\0"), parser.parse(), parser.canCheckArguments else { return nil }
        arguments = parser.arguments
    }

    static func unknownConversion(in literal: String) -> Unicode.Scalar? {
        guard !literal.unicodeScalars.contains("\0") else { return nil }
        var parser = Parser(input: literal.unicodeScalars[...])
        _ = parser.parse()
        return parser.unknownConversion
    }
}

private extension FoundationFormatString {
    enum Mode { case sequential, positional }

    struct Parser {
        var input: Substring.UnicodeScalarView
        var arguments = [Argument]()
        var unknownConversion: Unicode.Scalar?
        var canCheckArguments = true
        private var mode: Mode?

        init(input: Substring.UnicodeScalarView) {
            self.input = input
        }

        mutating func parse() -> Bool {
            while let next = input.popFirst() {
                if next == "%", !consume("%"), !consumeDirective() { return false }
            }
            return true
        }

        private mutating func consumeDirective() -> Bool {
            let valuePosition = consumePosition()
            let flags = input.prefix { "-+ #0".unicodeScalars.contains($0) }
            input = input[flags.endIndex...]
            guard consumeField() else { return false }
            if consume("."), !consumeField() { return false }
            var length = ""
            if let modifier = input.first, "hlqztjL".unicodeScalars.contains(modifier) {
                length = String(input.removeFirst())
                if ["h", "l"].contains(modifier), consume(modifier) { length += String(modifier) }
            }
            guard let conversion = input.popFirst() else { return false }
            guard isSupported(conversion, length: length) else { return handleOtherConversion(conversion) }
            // Foundation uses %#@name@ for a stringsdict substitution with its own value type.
            guard conversion != "@" || !flags.contains("#") else { return false }
            return record(valuePosition, conversion: conversion, length: length)
        }

        private mutating func consumeField() -> Bool {
            if consume("*") { return record(consumePosition(), conversion: "*", length: "") }
            _ = consumeDigits()
            return true
        }

        private mutating func consumePosition() -> Int? {
            let saved = input
            let digits = consumeDigits()
            guard !digits.isEmpty, consume("$") else {
                input = saved
                return nil
            }
            guard digits.first != "0", let index = Int(String(digits)) else { return 0 }
            return index
        }

        private mutating func record(_ index: Int?, conversion: Unicode.Scalar, length: String) -> Bool {
            let newMode: Mode = index == nil ? .sequential : .positional
            guard mode == nil || mode == newMode else { return false }
            mode = newMode
            let position = index ?? (arguments.count + 1)
            guard position > 0 else { return false }
            arguments.append(Argument(position: position, conversion: conversion, length: length))
            return true
        }

        private mutating func consume(_ scalar: Unicode.Scalar) -> Bool {
            guard input.first == scalar else { return false }
            input.removeFirst()
            return true
        }

        private mutating func consumeDigits() -> Substring.UnicodeScalarView {
            let digits = input.prefix { (48...57).contains($0.value) }
            input = input[digits.endIndex...]
            return digits
        }

        private mutating func handleOtherConversion(_ conversion: Unicode.Scalar) -> Bool {
            // %P (Pascal string), %n and nonstandard modifiers on known conversions have no type model here.
            if "@DdiUuOoXxCcSsPpnFfEeGgAa".unicodeScalars.contains(conversion) {
                canCheckArguments = false
                return true
            }
            if (33...126).contains(conversion.value),
               !"%#-+.*0123456789$[]hlLqztj".unicodeScalars.contains(conversion) {
                unknownConversion = conversion
            }
            return false
        }

        private func isSupported(_ conversion: Unicode.Scalar, length: String) -> Bool {
            switch conversion {
            case "d", "i", "u", "x", "X", "o": return length != "L"
            case "f", "F", "e", "E", "g", "G", "a", "A": return ["", "l", "L"].contains(length)
            case "@", "D", "U", "O", "C", "c", "s", "S", "p": return length.isEmpty
            default: return false
            }
        }
    }
}
