import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct NoSpaceInsideParensRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "no_space_inside_parens",
        name: "No Space Inside Parens",
        description: "Avoid spaces and tabs inside single-line parentheses",
        kind: .style,
        nonTriggeringExamples: #examples([
            "call(value)",
            "call()",
            "let result = (a + b)",
            "let value = call( /* comment */ value)",
            "let value = call(value /* comment */ )",
            "let value = call( /* comment */ )",
            "let text = \"( value )\"",
            "let text = \"\\( value )\"",
            "let text = #\"\\#( value )\"#",
            "let pattern = #/( value )/#",
            "call(\u{000C}value\u{000C})".asExample(excludeFromDocumentation: true),
            "call(\u{000B}value\u{000B})".asExample(excludeFromDocumentation: true),
            "call( value".asExample(excludeFromDocumentation: true),
            """
            call(
                value
            )
            """,
            """
            call( value,
                other )
            """,
        ]),
        triggeringExamples: #examples([
            "call(↓ value)",
            "call(value↓ )",
            "call(↓ value↓ )",
            "call(↓ )",
            "call(↓\tvalue↓\t)",
            "call(↓ \tvalue)",
            "let result = (↓ a + b↓ )",
            "let result = call(↓ (↓ value↓ )↓ )",
            "func foo(↓ x: Int↓ ) {}",
            "let value = call(↓ value /* comment */ )",
            "let value = call( /* comment */ value↓ )",
            "let values = items.sorted(by: >↓ )",
            "let text = \"\\(call(↓ value↓ ))\"".asExample(testWrappingInString: false),
            "let text = #\"\\#(call(↓ value↓ ))\"#".asExample(testWrappingInString: false),
            """
            let result = (
                call(↓ value↓ )
            )
            """,
        ])
    )
}

private extension NoSpaceInsideParensRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: TokenSyntax) {
            guard node.tokenKind == .leftParen, let parent = node.parent,
                  !parent.is(ExpressionSegmentSyntax.self),
                  let rightParen = parent.children(viewMode: .sourceAccurate)
                      .compactMap({ $0.as(TokenSyntax.self) })
                      .first(where: { $0.tokenKind == .rightParen }),
                  locationConverter.location(for: node.positionAfterSkippingLeadingTrivia).line ==
                      locationConverter.location(for: rightParen.positionAfterSkippingLeadingTrivia).line,
                  let next = node.nextToken(viewMode: .sourceAccurate),
                  let previous = rightParen.previousToken(viewMode: .sourceAccurate) else {
                return
            }
            checkGap(from: node, to: next)
            if previous.id != node.id {
                checkGap(from: previous, to: rightParen)
            }
        }

        private func checkGap(from left: TokenSyntax, to right: TokenSyntax) {
            let trivia = left.trailingTrivia + right.leadingTrivia
            guard !trivia.isEmpty, trivia.allSatisfy(\.isHorizontalWhitespace) else {
                return
            }
            violations.append(left.endPositionBeforeTrailingTrivia)
        }
    }
}
