import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ConfusableDocCommentScalarRule: Rule {
    var configuration = ConfusableScalarConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "confusable_doc_comment_scalar",
        name: "Confusable Doc Comment Scalar",
        description: "Identify Unicode scalars that resemble ASCII text in Swift documentation comments",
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
            "/// Καλημέρα",
            "// p\u{0430}ypal",
            "let value = \"p\u{0430}ypal\"",
        ]).skipWrappingInCommentTests().skipWrappingInStringTests(),
        triggeringExamples: #examples([
            "/// p↓\u{0430}ypal",
            "/** x↓\u{217F}y */",
        ]).skipWrappingInCommentTests().skipWrappingInStringTests()
    )
}

private extension ConfusableDocCommentScalarRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
            guard !configuration.excludes(file) else { return .skipChildren }
            let scanner = configuration.scanner
            for token in node.tokens(viewMode: .sourceAccurate) {
                inspect(token.leadingTrivia, at: token.position, with: scanner)
                inspect(token.trailingTrivia, at: token.endPositionBeforeTrailingTrivia, with: scanner)
            }
            return .skipChildren
        }

        private func inspect(_ trivia: Trivia, at start: AbsolutePosition, with scanner: UnicodeConfusableScanner) {
            var position = start
            for piece in trivia {
                defer { position += piece.sourceLength }
                switch piece {
                case let .docLineComment(text), let .docBlockComment(text):
                    violations += scanner.findings(in: text, at: position)
                default: break
                }
            }
        }
    }
}
