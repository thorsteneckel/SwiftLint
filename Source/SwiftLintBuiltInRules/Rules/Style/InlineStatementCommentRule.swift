import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct InlineStatementCommentRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "inline_statement_comment",
        name: "Inline Statement Comment",
        description: "Prefer a separate line for a comment after a complete statement",
        rationale: """
            This optional project style reports ordinary line comments immediately following the last token of a
            syntactically complete code-block item on the same line. It does not infer what the comment describes.
            Comments on their own lines and comments immediately following arguments before a call is complete are
            outside this check. Statements inside closure arguments are checked independently. Documentation and
            block comments, compiler directives, and malformed items are also outside this check.

            Known tool-directive prefixes and comments whose first word contains a colon are conservatively skipped;
            this may also skip ordinary prose. This is not a complete list of directives. Unlike
            `trailing_comment_spacing`, this rule checks placement rather than the number of spaces. A project may
            intentionally prefer inline comments. No comments are moved or changed automatically, because their
            association with code and line-scoped directives may matter.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "// Explanation\nlet value = 1",
            "let value = 1 /* explanation */",
            "let value = 1 /// documentation",
            "call(1, // argument note\n     2)",
            "let url = \"https://example.com/a//b\"",
            "let value = 1  // swift-format-ignore:next",
            "let value = 1  // NOTE: deliberately preserved",
            "let value = 1 /* explanation */ // another comment",
        ]),
        triggeringExamples: #examples([
            "let value = 1  ↓// explanation",
            "work()↓// explanation",
            "work(); ↓// explanation",
            "func work() {\n    return 1 ↓// explanation\n}",
        ])
    )
}

private extension InlineStatementCommentRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: CodeBlockItemSyntax) {
            guard !node.hasError, !isCompilerDirective(node),
                  let token = node.lastToken(viewMode: .sourceAccurate), token.presence == .present else {
                return
            }
            var position = token.endPositionBeforeTrailingTrivia
            for piece in token.trailingTrivia {
                switch piece {
                case .spaces, .tabs:
                    position += piece.sourceLength
                case .lineComment(let comment):
                    if !isDirective(comment) {
                        violations.append(position)
                    }
                    return
                default:
                    return
                }
            }
        }

        private func isCompilerDirective(_ node: CodeBlockItemSyntax) -> Bool {
            if node.item.is(IfConfigDeclSyntax.self) || node.item.is(PoundSourceLocationSyntax.self) {
                return true
            }
            guard let directive = node.item.as(MacroExpansionExprSyntax.self), directive.moduleSelector == nil else {
                return false
            }
            return ["warning", "error"].contains(directive.macroName.text)
        }

        private func isDirective(_ comment: String) -> Bool {
            let text = comment.dropFirst(2).trimmingCharacters(in: .whitespaces).lowercased()
            let firstWord = text.prefix { !$0.isWhitespace }
            if firstWord.contains(":") {
                return true
            }
            let prefixes = ["swiftlint", "swift-format", "sourcery", "periphery", "swiftgen", "nolint", "noqa",
                            "noinspection"]
            return prefixes.contains { text.hasPrefix($0) } || text.contains("swiftlint:")
        }
    }
}
