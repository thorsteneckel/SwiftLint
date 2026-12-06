import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ExtraTokenSpacingRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "extra_token_spacing",
        name: "Extra Token Spacing",
        description: "Use a single space between ordinary tokens. Deliberate alignment may trigger this rule. "
            + "Files with syntax errors are skipped. Closure signature `in` is handled separately",
        kind: .style,
        nonTriggeringExamples: #examples([
            "let result = value",
            "return value",
            "let value = 1    // aligned comment",
            "let value = \"two  spaces\"",
            "let value = \"\"\"\n  two  spaces\n  \"\"\"",
            "let value =\n    otherValue",
            "let\t value = 1",
            "if  condition {}",
            "guard  condition else { return }",
            "while  condition {}",
            "func  f() {}",
            "let f = { value  in value }",
            "let value  =  1",
            "let value = item  as  Any",
            "let value = item  is  String",
            "let /* comment */  value = 1",
            "let  =",
        ]),
        triggeringExamples: #examples([
            "let ↓ result = value",
            "return ↓ value",
            "return ↓  value",
            "for item ↓ in items {}",
            "let café = 1; return ↓ café",
            "let café = 1\nreturn ↓ café",
            "let a = 1\r\nreturn ↓ a",
        ])
    )
}

private extension ExtraTokenSpacingRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
            node.hasError ? .skipChildren : .visitChildren
        }

        override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
            guard let previous = token.previousToken(viewMode: .sourceAccurate),
                  previous.isOrdinarySpacingToken, token.isOrdinarySpacingToken,
                  !["if", "guard", "while", "func", "as", "is"].contains(previous.text),
                  !["as", "is"].contains(token.text),
                  !(token.text == "in" && token.parent?.is(ClosureSignatureSyntax.self) == true) else {
                return .visitChildren
            }
            let trivia = previous.trailingTrivia + token.leadingTrivia
            var spaces = 0
            for piece in trivia {
                guard case let .spaces(count) = piece else { return .visitChildren }
                spaces += count
            }
            if spaces > 1 {
                violations.append(previous.endPositionBeforeTrailingTrivia.advanced(by: 1))
            }
            return .visitChildren
        }
    }
}

private extension TokenSyntax {
    var isOrdinarySpacingToken: Bool {
        switch tokenKind {
        case .identifier, .keyword, .integerLiteral, .floatLiteral: true
        default: false
        }
    }
}
