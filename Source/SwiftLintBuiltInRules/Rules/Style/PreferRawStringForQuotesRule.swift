import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct PreferRawStringForQuotesRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_raw_string_for_quotes",
        name: "Prefer Raw String for Quotes",
        description: "Use extended string delimiters when they can replace repeated quote escapes",
        rationale: """
            Check single-line literals whose only escapes are double quotes. The suggested delimiter length
            accounts for every run of number signs after a quote. Report only if removing the escape characters
            compensates for both new delimiters. Interpolations and other escapes retain their original spelling.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            #"let text = "one \" quote""#,
            #"let text = "say \"hello\" on\nanother line""#,
            ##"let text = #"say "hello""#"##,
            ##"let text = "a \"# marker and \" another quote""##,
        ]),
        triggeringExamples: #examples([
            #"let text = ↓"say \"hello\"""#.asExample(testWrappingInString: false),
            #"let json = ↓"{\"id\":\"a\"}""#.asExample(testWrappingInString: false),
        ])
    )
}

private extension PreferRawStringForQuotesRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: StringLiteralExprSyntax) {
            guard !node.hasError, node.openingPounds == nil, node.openingQuote.tokenKind == .stringQuote,
                  node.segments.count == 1, let segment = node.segments.first?.as(StringSegmentSyntax.self),
                  quotingWouldBenefit(segment.content.text) else { return }
            violations.append(node.openingQuote.positionAfterSkippingLeadingTrivia)
        }

        private func quotingWouldBenefit(_ text: String) -> Bool {
            var bytes = text.utf8.makeIterator()
            var quoteCount = 0
            var hashesAfterQuote: Int?
            var requiredHashes = 1
            while let byte = bytes.next() {
                switch byte {
                case 92:  // backslash
                    guard bytes.next() == 34 else { return false }
                    quoteCount += 1
                    hashesAfterQuote = 0
                case 35:  // number sign
                    if let count = hashesAfterQuote {
                        hashesAfterQuote = count + 1
                        requiredHashes = max(requiredHashes, count + 2)
                    }
                default:
                    hashesAfterQuote = nil
                }
            }
            return quoteCount >= 2 * requiredHashes
        }
    }
}
