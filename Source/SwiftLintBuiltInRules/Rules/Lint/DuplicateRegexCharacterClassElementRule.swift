import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DuplicateRegexCharacterClassElementRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "duplicate_regex_character_class_element",
        name: "Duplicate Regex Character Class Element",
        description: "Review repeated ASCII letters and digits in a simple regex character class",
        rationale: """
            A repeated literal character in the same character class may be unintended. This optional advisory
            checks native Swift regex literals whose entire pattern consists of ASCII letters and digits, positive or
            negated character classes containing ASCII letters and digits, and optional outer `^` and `$` anchors.
            It reports every repeated occurrence within each class after the first. Escapes, ranges, Unicode,
            nested classes, set operations, quantifiers, options, other regex syntax, and RegexBuilder are outside
            this narrow check.
            Repetition can be intentional, so no automatic correction is offered.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "let regex = #/[abc]/#",
            "let regex = #/[aA0]/#",
            "let regex = #/[a]/#",
            "let regex = #/[ab][ab]/#",
            "let regex = #/[a-a]/#",
            "let regex = #/[^ab]/#",
            "let regex = #/[^]/#",
            "let regex = #/[a\\a]/#",
            "let regex = #/[éé]/#",
            "let regex = #/[aa&&[a]]/#",
            "let regex = #/(?i)[aa]/#",
            "let regex = #/prefix[aa]+/#",
            "let regex = #/[aa]suffix?/#",
            "let regex = #/[aa][b-cc]/#",
            "let regex = #/[aa][b\\b]/#",
            "let regex = #/[^aa][^]/#",
            "let pattern = \"[aa]\"",
            "// let regex = #/[aa]/#",
            "let regex = #/[aa]/".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let regex = /[a↓a]/",
            "let regex = #/[ab↓a]/#",
            "let regex = ##/[0↓0]/##",
            "let regex = #/[a↓a↓a]/#",
            "let regex = #/[ab↓a↓b]/#",
            "let regex = #/prefix[ab↓a]suffix/#",
            "let regex = #/^[a↓a]$/#",
            "let regex = #/[a↓a]middle[b↓b]/#",
            "let regex = #/[^a↓a]/#",
            "let regex = #/^[a↓a]middle[^b↓b]$/#",
            "let emoji = \"😀\"; let regex = #/[a↓a]/#".asExample(testWrappingInString: false),
        ])
    )
}

private extension DuplicateRegexCharacterClassElementRule {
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
                    continue
                }
                guard bytes[index] == 91 else { return }  // [
                index += 1
                if index < end, bytes[index] == 94 {
                    index += 1
                }  // ^
                let classStart = index
                var seen = Set<UInt8>()
                while index < end, isASCIIAlphanumeric(bytes[index]) {
                    if !seen.insert(bytes[index]).inserted {
                        offsets.append(index)
                    }
                    index += 1
                }
                guard index > classStart, index < end, bytes[index] == 93 else { return }  // ]
                index += 1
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
