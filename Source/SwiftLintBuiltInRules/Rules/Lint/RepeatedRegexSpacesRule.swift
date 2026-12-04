import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct RepeatedRegexSpacesRule: Rule {
    var configuration = RepeatedRegexSpacesConfiguration()

    static let description = RuleDescription(
        identifier: "repeated_regex_spaces",
        name: "Repeated Regex Spaces",
        description: "Make consecutive literal spaces in a regex easy to count",
        rationale: """
            A single-line Swift regex literal or a constant string passed to Regex or NSRegularExpression
            can contain a run of spaces that all participate in matching. Consider a counted repetition
            when the number of spaces is significant. The rule reports once per pattern and leaves the
            spelling to its author. Set minimum_spaces to change the threshold (at least two).
            Character classes, escaped spaces, and whitespace in extended mode are excluded.
            Dynamic patterns, multiline regex literals, quoted runs, unsupported group constructs
            and unrecognized initializer options are skipped.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "let regex = #/one two/#",
            "let regex = #/[  ]/#",
            "let regex = #/a\\  b/#",
            "let regex = #/(?x:a  b)/#",
            #"let regex = try NSRegularExpression(pattern: "a  b", options: .allowCommentsAndWhitespace)"#,
            #"let text = "a  b""#,
        ]),
        triggeringExamples: #examples([
            "let regex = ↓#/one  two/#",
            "let regex = ↓/(?x:a  b)c  d/",
            #"let regex = try Regex(↓"a  b")"#,
            ##"let regex = try NSRegularExpression(pattern: ↓#"a  b"#)"##,
        ])
    )
}

private extension RepeatedRegexSpacesRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: RegexLiteralExprSyntax) {
            check(StaticRegexPattern(node))
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            check(StaticRegexPattern(node))
        }

        private func check(_ pattern: StaticRegexPattern?) {
            guard let pattern, pattern.text.contains("  ") else { return }
            var scanner = RegexSpaceScanner(pattern: pattern)
            if scanner.longestRun() >= configuration.minimumSpaces, pattern.isValid {
                violations.append(pattern.position)
            }
        }
    }
}

/// Tracks literal runs separately from classes, escapes, group options and quantifiers.
private struct RegexSpaceScanner {
    private var input: Substring.UnicodeScalarView
    private var ignoresWhitespace: Bool
    private var enclosingModes = [Bool]()
    private var classDepth = 0

    init(pattern: StaticRegexPattern) {
        input = pattern.text[...].unicodeScalars
        ignoresWhitespace = pattern.ignoresWhitespace
    }

    mutating func longestRun() -> Int {
        var longest = 0
        while let char = input.popFirst() {
            switch char {
            case "\\":
                guard let escaped = input.popFirst(), escaped != "Q" else { return 0 }
                if input.first == "{", !consume(through: "}") { return 0 }
            case "[":
                // Some engines accept ] as a literal in the first position of a class.
                guard input.first != "]", !input.starts(with: "^]".unicodeScalars) else { return 0 }
                classDepth += 1
            case "]":
                classDepth = max(0, classDepth - 1)
            case _ where classDepth > 0:
                continue
            case "(":
                guard enterGroup() else { return 0 }
            case ")":
                guard let previous = enclosingModes.popLast() else { return 0 }
                ignoresWhitespace = previous
            case "{":
                guard consume(through: "}") else { return 0 }
            case "#" where ignoresWhitespace:
                input = input.drop(while: { !Character($0).isNewline })
            case " " where !ignoresWhitespace:
                let rest = input.prefix(while: { $0 == " " })
                longest = max(longest, 1 + rest.count)
                input = input[rest.endIndex...]
            default:
                continue
            }
        }
        return longest
    }

    private mutating func enterGroup() -> Bool {
        guard input.first != "*" else { return false }
        let previous = ignoresWhitespace
        guard input.first == "?" else {
            enclosingModes.append(previous)
            return true
        }
        input.removeFirst()
        if input.first == "#" { return consume(through: ")") }
        var enabled = true
        while let flag = input.popFirst() {
            switch flag {
            case "-": enabled = false
            case "x": ignoresWhitespace = enabled
            case "i", "s", "m": continue
            case ":", "=", "!":
                enclosingModes.append(previous)
                return true
            case ")": return true
            default: return false
            }
        }
        return false
    }

    private mutating func consume(through end: Unicode.Scalar) -> Bool {
        guard let index = input.firstIndex(of: end) else { return false }
        input = input[input.index(after: index)...]
        return true
    }
}
