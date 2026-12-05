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
    private var scope: RegexPatternScope

    init(pattern: StaticRegexPattern) {
        input = pattern.text[...].unicodeScalars
        scope = RegexPatternScope(ignoresWhitespace: pattern.ignoresWhitespace)
    }

    mutating func longestRun() -> Int {
        var longest = 0
        while let char = input.popFirst() {
            if char == "\\" {
                guard let escaped = input.popFirst(), escaped != "Q" else { return 0 }
                if input.first == "{", !consume(through: "}") {
                    return 0
                }
                continue
            }
            switch scope.classify(char, consuming: &input) {
            case .unsupported: return 0
            case .syntax: continue
            case .content:
                guard !scope.isInClass else { continue }
                if char == "{", !consume(through: "}") {
                    return 0
                }
                if char == " ", !scope.ignoresWhitespace {
                    let rest = input.prefix(while: { $0 == " " })
                    longest = max(longest, 1 + rest.count)
                    input = input[rest.endIndex...]
                }
            }
        }
        return longest
    }

    private mutating func consume(through end: Unicode.Scalar) -> Bool {
        guard let index = input.firstIndex(of: end) else { return false }
        input = input[input.index(after: index)...]
        return true
    }
}
