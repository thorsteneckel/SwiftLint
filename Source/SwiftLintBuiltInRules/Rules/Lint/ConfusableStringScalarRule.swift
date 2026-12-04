import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ConfusableStringScalarRule: Rule {
    var configuration = ConfusableScalarConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "confusable_string_scalar",
        name: "Confusable String Scalar",
        description: "Identify Unicode scalars that resemble ASCII text in Swift string literals",
        rationale: """
            Unicode 18.0 UTS #39 lists visually confusable scalars. In an otherwise ASCII-looking word,
            a documented counterpart can make two different spellings look alike. Each diagnostic names
            the source code point and its printable ASCII counterpart. Words written entirely in another
            script and words with non-ASCII letters without such a mapping are accepted.

            Allow intentional spellings with `allowed_words` or `allowed_scalars` (for example U+0430).
            Configure `excluded_path_components` for localization and Unicode fixtures, and enable
            `check_punctuation` to also inspect mapped punctuation and symbols outside words.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "let greeting = \"Καλημέρα\"",
            "let word = \"café\"",
            #"let scalar = "\u{0430}""#,
        ]).skipWrappingInCommentTests().skipWrappingInStringTests(),
        triggeringExamples: #examples([
            "let spelling = \"p↓\u{0430}ypal\"",
        ]).skipWrappingInCommentTests().skipWrappingInStringTests()
    )
}

private extension ConfusableStringScalarRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visit(_ node: StringSegmentSyntax) -> SyntaxVisitorContinueKind {
            guard !configuration.excludes(file) else { return .skipChildren }
            let pounds = node.parent?.parent?.as(StringLiteralExprSyntax.self)?.openingPounds?.text ?? ""
            let token = node.content
            let text = token.text
            let position = token.positionAfterSkippingLeadingTrivia
            let scanner = configuration.scanner
            var start = text.startIndex
            while let escape = text[start...].range(of: "\\" + pounds) {
                inspect(text[start..<escape.lowerBound], in: text, at: position, with: scanner)
                start = escape.upperBound
                guard start < text.endIndex else { break }
                if text[start...].hasPrefix("u{"), let end = text[start...].firstIndex(of: "}") {
                    start = text.index(after: end)
                } else {
                    start = text.unicodeScalars.index(after: start)
                }
            }
            inspect(text[start...], in: text, at: position, with: scanner)
            return .skipChildren
        }

        private func inspect(
            _ part: Substring,
            in text: String,
            at position: AbsolutePosition,
            with scanner: UnicodeConfusableScanner
        ) {
            let start = position.advanced(by: text[..<part.startIndex].utf8.count)
            violations += scanner.findings(in: String(part), at: start)
        }
    }
}
