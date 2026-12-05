/// The argument slots consumed by a literal Foundation format, including dynamic width and precision.
struct FoundationFormatString {
    struct Argument {
        /// One-based position in the argument list.
        let position: Int
        let conversion: Unicode.Scalar
        let length: String
    }

    enum Positioning { case sequential, numbered, mixed }

    struct ArgumentLayout {
        let positioning: Positioning
        let positionsAreSequential: Bool
    }

    let arguments: [Argument]

    init?(_ literal: String) {
        guard let parser = Self.argumentParser(for: literal), parser.positioning != .mixed else { return nil }
        arguments = parser.arguments
    }

    static func argumentLayout(in literal: String) -> ArgumentLayout? {
        guard let parser = argumentParser(for: literal), let positioning = parser.positioning else { return nil }
        return ArgumentLayout(positioning: positioning,
                              positionsAreSequential: parser.arguments.enumerated().allSatisfy {
                                  $0.element.position == $0.offset + 1
                              })
    }

    private static func argumentParser(for literal: String) -> Parser? {
        guard !literal.unicodeScalars.contains("\0") else { return nil }
        var parser = Parser(input: literal.unicodeScalars[...])
        return parser.parse() && parser.canCheckArguments ? parser : nil
    }

    static func unknownConversion(in literal: String) -> Unicode.Scalar? {
        guard case let .conversion(scalar) = issue(in: literal) else { return nil }
        return scalar
    }

    static func malformedSpecifier(in literal: String) -> String? {
        guard case let .syntax(reason) = issue(in: literal) else { return nil }
        return reason
    }

    private static func issue(in literal: String) -> Issue? {
        guard !literal.unicodeScalars.contains("\0") else { return nil }
        var parser = Parser(input: literal.unicodeScalars[...])
        _ = parser.parse()
        return parser.issue
    }
}

private extension FoundationFormatString {
    enum Issue { case conversion(Unicode.Scalar), syntax(String) }

    struct Parser {
        var input: Substring.UnicodeScalarView
        var arguments = [Argument]()
        var issue: Issue?
        var canCheckArguments = true
        var positioning: Positioning?

        init(input: Substring.UnicodeScalarView) {
            self.input = input
        }

        mutating func parse() -> Bool {
            while let next = input.popFirst() {
                if next == "%", !consume("%"), !consumeDirective() {
                    return false
                }
            }
            return true
        }

        private mutating func consumeDirective() -> Bool {
            let valuePosition = consumePosition()
            guard valuePosition != 0 else { return false }
            let flags = input.prefix { "-+ #0".unicodeScalars.contains($0) }
            input = input[flags.endIndex...]
            guard consumeField() else { return false }
            if consume("."), !consumeField() {
                return false
            }
            var length = ""
            if let modifier = input.first, "hlqztjL".unicodeScalars.contains(modifier) {
                length = String(input.removeFirst())
                if ["h", "l"].contains(modifier), consume(modifier) {
                    length += String(modifier)
                }
            }
            guard let conversion = input.popFirst() else {
                issue = .syntax("Complete the format directive or use '%%' for a literal percent sign")
                return false
            }
            guard isSupported(conversion, length: length) else { return handleOtherConversion(conversion) }
            // Foundation uses %#@name@ for a stringsdict substitution with its own value type.
            guard conversion != "@" || !flags.contains("#") else { return false }
            return record(valuePosition, conversion: conversion, length: length)
        }

        private mutating func consumeField() -> Bool {
            if consume("*") {
                return record(consumePosition(), conversion: "*", length: "")
            }
            let digits = consumeDigits()
            guard digits.isEmpty || Int32(String(digits)) != nil else {
                issue = .syntax("A literal format width or precision must fit in a signed 32-bit integer")
                return false
            }
            return true
        }

        private mutating func consumePosition() -> Int? {
            let saved = input
            let digits = consumeDigits()
            guard !digits.isEmpty, consume("$") else {
                input = saved
                return nil
            }
            guard let index = Int8(String(digits)), index > 0 else {
                issue = .syntax("Numbered Foundation format positions must be between 1 and 127")
                return 0
            }
            return Int(index)
        }

        private mutating func record(_ index: Int?, conversion: Unicode.Scalar, length: String) -> Bool {
            let style: Positioning = index == nil ? .sequential : .numbered
            positioning = positioning == nil || positioning == style ? style : .mixed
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
                issue = .conversion(conversion)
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
