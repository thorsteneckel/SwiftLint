/// Tracks group-scoped free-spacing options and character classes while examining regex source.
struct RegexPatternScope {
    enum ScalarRole {
        case content
        case syntax
        case unsupported
    }

    private(set) var ignoresWhitespace: Bool
    private var enclosingModes = [Bool]()
    private var classDepth = 0

    var isInClass: Bool { classDepth > 0 }

    init(ignoresWhitespace: Bool) {
        self.ignoresWhitespace = ignoresWhitespace
    }

    mutating func classify(_ char: Unicode.Scalar, consuming input: inout Substring.UnicodeScalarView) -> ScalarRole {
        switch char {
        case "[":
            // A leading unescaped ] is literal in some regex dialects.
            guard input.first != "]", !input.starts(with: "^]".unicodeScalars) else { return .unsupported }
            classDepth += 1
        case "]":
            classDepth = max(0, classDepth - 1)
        case "#" where ignoresWhitespace:
            input = input.drop(while: { !Character($0).isNewline })
        case "(" where !isInClass:
            return enterGroup(consuming: &input)
        case ")" where !isInClass:
            guard let previous = enclosingModes.popLast() else { return .unsupported }
            ignoresWhitespace = previous
        default:
            return .content
        }
        return .syntax
    }

    private mutating func enterGroup(consuming input: inout Substring.UnicodeScalarView) -> ScalarRole {
        guard input.first != "*" else { return .unsupported }
        let previous = ignoresWhitespace
        guard input.first == "?" else {
            enclosingModes.append(previous)
            return .syntax
        }
        input.removeFirst()
        if input.first == "#" {
            guard let end = input.firstIndex(of: ")") else { return .unsupported }
            input = input[input.index(after: end)...]
            return .syntax
        }
        return consumeFlags(in: &input, previous: previous)
    }

    private mutating func consumeFlags(in input: inout Substring.UnicodeScalarView, previous: Bool) -> ScalarRole {
        var enabled = true
        while let flag = input.popFirst() {
            switch flag {
            case "-": enabled = false
            case "x": ignoresWhitespace = enabled
            case "i", "s", "m": continue
            case ":", "=", "!":
                enclosingModes.append(previous)
                return .syntax
            case ")": return .syntax
            default: return .unsupported
            }
        }
        return .unsupported
    }
}
