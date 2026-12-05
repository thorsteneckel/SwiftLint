import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct MixedCaseRegexRangeRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "mixed_case_regex_range",
        name: "Mixed Case Regex Range",
        description: "Review the ASCII range A-z in simple regex character classes",
        rationale: """
            The ASCII range A-z includes six punctuation characters between Z and a as well as letters.
            In a negated class, those punctuation characters are part of the excluded set. This optional advisory
            checks native Swift regex literals whose entire pattern consists of ASCII letters, digits and exact
            `[A-z]` or `[^A-z]` classes, with optional outer `^` and `$` anchors. It reports each such class.
            The punctuation may be intentional, so the rule cannot infer the author's intent and offers no
            automatic correction. Other classes, escapes, quantifiers, groups, options, character-class set
            operations, strings passed to regex engines and malformed literals are outside this narrow check.
            It does not interpret arbitrary regex text or assert equivalence with a Unicode letter category.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "let regex = #/[A-Za-z]/#",
            "let regex = #/[A-z&&[a-z]]/#",
            "let regex = #/\\Q[A-z]\\E/#",
            "let regex = #/(?i)[A-z]/#",
            "let regex = #/prefix[A-z]+/#",
            "let regex = #/[A-z]suffix?/#",
            "let regex = #/[A-z][a-z]/#",
            "let regex = #/[A-z]\\d/#",
            "let regex = #/[^A-z][a-z]/#",
            "let regex = #/[^A-z]+/#",
            "let pattern = \"[A-z]\"",
            "// let regex = #/[A-z]/#",
            "let regex = #/[A-z]/".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let regex = /↓[A-z]/",
            "let regex = #/↓[A-z]/#",
            "let regex = ##/↓[A-z]/##",
            "let regex = #/^↓[A-z]$/#",
            "let regex = #/prefix↓[A-z]suffix/#",
            "let regex = #/↓[A-z]middle↓[A-z]/#",
            "let regex = #/↓[^A-z]/#",
            "let regex = #/^↓[A-z]middle↓[^A-z]$/#",
            "let regex = #/↓[^A-z]↓[^A-z]/#",
            "let emoji = \"😀\"; let regex = #/^↓[A-z]middle↓[^A-z]$/#".asExample(testWrappingInString: false),
        ])
    )
}

private extension MixedCaseRegexRangeRule {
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

            let mixedCaseClasses: [[UInt8]] = [
                [91, 65, 45, 122, 93],  // [A-z]
                [91, 94, 65, 45, 122, 93],  // [^A-z]
            ]
            var offsets: [Int] = []
            while index < end {
                if isASCIIAlphanumeric(bytes[index]) {
                    index += 1
                    continue
                }
                guard let match = mixedCaseClasses.first(where: { candidate in
                    end - index >= candidate.count &&
                        bytes[index..<(index + candidate.count)].elementsEqual(candidate)
                }) else { return }
                offsets.append(index)
                index += match.count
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
