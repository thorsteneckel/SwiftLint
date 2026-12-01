import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct TrailingCommentSpacingRule: Rule {
    var configuration = TrailingCommentSpacingConfiguration()

    static let description = RuleDescription(
        identifier: "trailing_comment_spacing",
        name: "Trailing Comment Spacing",
        description: "Separate a trailing line comment from code with a minimum number of spaces",
        rationale: """
            A consistent gap makes a comment at the end of a code line easier to distinguish from the code. The
            default minimum of two spaces follows the Google Swift Style Guide and matches the default value of
            swift-format's spacesBeforeEndOfLineComments setting. This rule allows additional spaces, while the
            formatter's setting specifies an exact number.

            Only line comments immediately following a token, with spaces or no whitespace in between, are checked.
            Comments preceded by other trivia and documentation comments are not checked.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let value = 1  // comment",
            "let value = 1   // aligned comment",
            "let value = 1\t// tab before comment",
            "let value = 1 \t// mixed whitespace",
            "let value = 1\u{000C}// comment".asExample(excludeFromDocumentation: true),
            "let value = 1\u{000B}// comment".asExample(excludeFromDocumentation: true),
            "let value = 1 /* explanation */ // comment",
            "let value = 1 /*\n explanation */ // comment",
            "/* block */ // comment without code",
            "// comment without code\nlet value = 1",
            "let value = 1 /// documentation comment",
            "let url = \"https://example.com/a//b\"",
            ##"let value = #"text // not a comment"#"##,
            ##"let pattern = #/https?://example[.]com/#"##,
            "let value = 1\r\n// own line\r\n",
            "let value = 1  // comment\r\nlet other = 2",
            "let value = 1 // comment".asExample(configuration: ["minimum_spaces": 1]),
            "let value = 1//comment".asExample(configuration: ["minimum_spaces": 0]),
        ]),
        triggeringExamples: #examples([
            "let value = 1↓//comment",
            "let value = 1 ↓// comment",
            "let value = 1 ↓// comment at end of file",
            "let value = 1 ↓// comment\r\nlet other = 2",
            "let emoji = \"😀\" ↓// comment",
            "let value = left + right ↓// comment",
            "let value = 1  ↓// comment".asExample(configuration: ["minimum_spaces": 3]),
            "let value = 1 ↓// comment".asExample(configuration: ["minimum_spaces": -1]),
        ])
    )
}

private extension TrailingCommentSpacingRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
            var position = token.endPositionBeforeTrailingTrivia
            var spaces = 0
            for piece in token.trailingTrivia {
                switch piece {
                case .spaces(let count):
                    spaces += count
                case .lineComment:
                    if spaces < configuration.minimumSpaces {
                        violations.append(position)
                    }
                    return .visitChildren
                default:
                    return .visitChildren
                }
                position += piece.sourceLength
            }
            return .visitChildren
        }
    }
}
