import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct RegexControlCharacterRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "regex_control_character",
        name: "Regex Control Character",
        description: "Review raw or numerically encoded C0 control characters in a regex",
        rationale: """
            A raw control character or a numeric escape for U+0000 through U+001F can be difficult to spot.
            This advisory checks native single-line regex literals and constant Swift strings passed to Regex
            or NSRegularExpression. Swift string escapes are decoded before regex escapes are interpreted.
            Named regex escapes such as \\t or \\n are explicit and allowed. An escaped backslash followed by
            digits is literal text. Quoted runs are checked for raw controls. Dynamic inputs, unsupported
            group constructs, multiline regex literals and unrecognized initializer options are skipped.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            #"let regex = #/\t\n/#"#,
            #"let regex = #/\\x07/#"#,
            #"let regex = #/\x20/#"#,
            #"let regex = #/\Q\x01\E/#"#,
            ##"let regex = try NSRegularExpression(pattern: #"\t"#)"##,
        ]),
        triggeringExamples: #examples([
            #"let regex = ↓#/a[\x07]b/#"#,
            #"let regex = ↓#/\u{41 1B}/#"#,
            #"let regex = try Regex(↓"\u{7}")"#,
            ##"let regex = try NSRegularExpression(pattern: ↓#"\u001F"#)"##,
        ])
    )
}

private extension RegexControlCharacterRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: RegexLiteralExprSyntax) {
            check(StaticRegexPattern(node))
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            check(StaticRegexPattern(node))
        }

        private func check(_ pattern: StaticRegexPattern?) {
            guard let pattern else { return }
            var scanner = ControlCharacterScanner(pattern: pattern)
            if scanner.containsControl(), pattern.isValid {
                violations.append(pattern.position)
            }
        }
    }
}

private struct ControlCharacterScanner {
    private var input: Substring.UnicodeScalarView
    private let dialect: StaticRegexPattern.Dialect
    private var scope: RegexPatternScope

    init(pattern: StaticRegexPattern) {
        input = pattern.text[...].unicodeScalars
        dialect = pattern.dialect
        scope = RegexPatternScope(ignoresWhitespace: pattern.ignoresWhitespace)
    }

    mutating func containsControl() -> Bool {
        while let char = input.popFirst() {
            if char == "\\" {
                guard let escape = input.popFirst() else { return false }
                let found = escape == "Q" ? quotedRunContainsControl() : numericEscapeIsControl(escape)
                if found {
                    return true
                }
            } else {
                switch scope.classify(char, consuming: &input) {
                case .unsupported: return false
                case .syntax: continue
                case .content:
                    if char.value < 32, !(scope.ignoresWhitespace && char.properties.isPatternWhitespace) {
                        return true
                    }
                }
            }
        }
        return false
    }

    private mutating func numericEscapeIsControl(_ escape: Unicode.Scalar) -> Bool {
        let isSwift = dialect == .swift
        switch escape {
        case "x" where input.first != "{":
            let digits = takeDigits(count: 2, radix: 16)
            return digits.isEmpty ? isSwift : isControl(digits, radix: 16)
        case "u" where input.first != "{", "U":
            let count = escape == "u" ? 4 : 8
            let digits = takeDigits(count: count, radix: 16)
            return digits.count == count && isControl(digits, radix: 16)
        case "0":
            let digits = takeDigits(count: 3, radix: 8)
            return digits.isEmpty ? isSwift : isControl(digits, radix: 8)
        case "x", "u", "o", "N":
            guard let body = takeBracedContents() else { return false }
            return bracedEscapeIsControl(escape, body: body)
        default:
            return escape.value < 32
        }
    }

    private func bracedEscapeIsControl(_ escape: Unicode.Scalar, body: String) -> Bool {
        switch escape {
        case "x": return isControl(body, radix: 16)
        case "u" where dialect == .swift:
            return body.split(whereSeparator: \.isWhitespace).contains { isControl($0, radix: 16) }
        case "o" where dialect == .swift: return isControl(body, radix: 8)
        case "N" where dialect == .swift && body.hasPrefix("U+"): return isControl(body.dropFirst(2), radix: 16)
        default: return false
        }
    }

    private func isControl(_ digits: some StringProtocol, radix: Int) -> Bool {
        UInt32(digits, radix: radix).map { $0 < 32 } == true
    }

    private mutating func takeDigits(count: Int, radix: Int) -> String {
        let digits = input.prefix(count).prefix { char in
            guard let value = Character(char).hexDigitValue else { return false }
            return value < radix
        }
        input = input[digits.endIndex...]
        return String(digits)
    }

    private mutating func takeBracedContents() -> String? {
        guard input.first == "{", let end = input.firstIndex(of: "}") else { return nil }
        let contents = String(input.dropFirst()[..<end])
        input = input[input.index(after: end)...]
        return contents
    }

    private mutating func quotedRunContainsControl() -> Bool {
        while let char = input.popFirst() {
            if char.value < 32 {
                return true
            }
            if char == "\\", input.first == "E" {
                input.removeFirst()
                break
            }
        }
        return false
    }
}
