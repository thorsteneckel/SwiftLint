import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct SingleOccurrenceRegexQuantifierRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "single_occurrence_regex_quantifier",
        name: "Single Occurrence Regex Quantifier",
        description: "Review an exactly-once quantifier on a simple regex literal atom",
        rationale: """
            An exactly-once quantifier on a simple atom may be more complex than needed. This optional advisory
            checks native Swift regex literals whose entire pattern consists of ASCII letters, digits and simple
            positive or negated ASCII alphanumeric classes, each optionally followed by `{1}`, with optional outer
            `^` and `$` anchors. Groups, captures, escapes, ranges, Unicode, options, other quantifiers, strings
            passed to regex engines, and RegexBuilder are outside this narrow check. The quantifier may be
            intentional, and the rule makes no general equivalence claim or automatic correction.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "let regex = #/a/#",
            "let regex = #/a{2}/#",
            "let regex = #/a{1,1}/#",
            "let regex = #/a{1,}/#",
            "let regex = #/a{1}?/#",
            "let regex = #/a{1}+/#",
            "let regex = #/(a){1}/#",
            "let regex = #/[a-z]{1}/#",
            "let regex = #/\\d{1}/#",
            "let regex = #/é{1}/#",
            "let regex = #/(?i)a{1}/#",
            "let regex = #/a{1}b+/#",
            "let regex = #/a{1}[b-c]{1}/#",
            "let regex = #/a{1}[^]{1}/#",
            "let regex = #/a{1}b{1}?/#",
            "let pattern = \"a{1}\"",
            "// let regex = #/a{1}/#",
            "let regex = #/a{1}/".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let regex = /a↓{1}/",
            "let regex = #/Z↓{1}/#",
            "let regex = ##/0↓{1}/##",
            "let regex = #/^a↓{1}$/#",
            "let regex = #/ab↓{1}cd/#",
            "let regex = #/a↓{1}b↓{1}/#",
            "let regex = #/[ab]↓{1}x[^c]↓{1}/#",
            "let emoji = \"😀\"; let regex = #/a↓{1}/#".asExample(testWrappingInString: false),
        ])
    )
}

private extension SingleOccurrenceRegexQuantifierRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: RegexLiteralExprSyntax) {
            guard !node.hasError, node.openingSlash.presence == .present,
                  node.closingSlash.presence == .present, node.regex.presence == .present,
                  node.openingPounds?.text == node.closingPounds?.text,
                  case let .regexLiteralPattern(pattern) = node.regex.tokenKind else { return }

            let bytes = Array(pattern.utf8)
            var index = bytes.first == 94 ? 1 : 0  // ^
            let end = bytes.last == 36 ? bytes.count - 1 : bytes.count  // $
            guard index < end else { return }

            var offsets: [Int] = []
            while index < end {
                if isASCIIAlphanumeric(bytes[index]) {
                    index += 1
                } else {
                    guard bytes[index] == 91 else { return }  // [
                    index += 1
                    if index < end, bytes[index] == 94 {
                        index += 1
                    }  // ^
                    let classStart = index
                    while index < end, isASCIIAlphanumeric(bytes[index]) {
                        index += 1
                    }
                    guard index > classStart, index < end, bytes[index] == 93 else { return }  // ]
                    index += 1
                }

                if index < end, bytes[index] == 123 {  // {
                    guard end - index >= 3, bytes[index + 1] == 49, bytes[index + 2] == 125 else { return }
                    offsets.append(index)
                    index += 3
                }
            }
            violations.append(contentsOf: offsets.map {
                node.regex.positionAfterSkippingLeadingTrivia.advanced(by: $0)
            })
        }

        private func isASCIIAlphanumeric(_ byte: UInt8) -> Bool {
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
        }
    }
}
