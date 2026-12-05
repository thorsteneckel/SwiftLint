import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct SingleCharacterRegexClassRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "single_character_regex_class",
        name: "Single Character Regex Class",
        description: "Review single ASCII letter or digit character classes in regex literals",
        rationale: """
            A positive character class containing one ordinary character may be more complex than needed.
            This optional advisory checks native Swift regex literals whose entire pattern consists of ASCII
            letters and digits, single-letter or single-digit classes, and optional outer `^` and `$` anchors.
            It reports each such class. Escapes, Unicode, ranges, nested classes, options, other regex syntax,
            strings passed to regex engines, and RegexBuilder are outside this check. A class may be intentional,
            and the rule makes no general equivalence claim or automatic correction.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let regex = #/a/#",
            "let regex = #/[aa]/#",
            "let regex = #/[aA]/#",
            "let regex = #/[^a]/#",
            "let regex = #/[.]/#",
            "let regex = #/[-]/#",
            "let regex = #/[\\d]/#",
            "let regex = #/[é]/#",
            "let regex = #/[a-z]/#",
            "let regex = #/[a&&[a]]/#",
            "let regex = #/(?i)[a]/#",
            "let regex = #/\\[a]/#",
            "let regex = #/\\Q[a]\\E/#",
            "let regex = #/[[a]]/#",
            "let regex = #/(?x) [a]/#",
            "let regex = #/prefix[a]+/#",
            "let regex = #/[a]suffix?/#",
            "let pattern = \"[a]\"",
            "// let regex = #/[a]/#",
            "let regex = #/[a]/".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let regex = /↓[a]/",
            "let regex = #/↓[Z]/#",
            "let regex = ##/↓[0]/##",
            "let regex = #/prefix↓[a]suffix/#",
            "let regex = #/^↓[a]$/#",
            "let regex = #/↓[a]middle↓[B]/#",
            "let emoji = \"😀\"; let regex = #/↓[a]/#".asExample(testWrappingInString: false),
        ])
    )
}

private extension SingleCharacterRegexClassRule {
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
                } else if bytes[index] == 91, index + 2 < end,  // [
                          isASCIIAlphanumeric(bytes[index + 1]), bytes[index + 2] == 93 {  // ]
                    offsets.append(index)
                    index += 3
                } else {
                    return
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
