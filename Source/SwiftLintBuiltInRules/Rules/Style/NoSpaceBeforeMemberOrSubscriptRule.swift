import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct NoSpaceBeforeMemberOrSubscriptRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "no_space_before_member_or_subscript",
        name: "No Space Before Member or Subscript",
        description: "Avoid spaces and tabs before member access and subscript brackets on the same line",
        rationale: """
            This rule checks the gap between a base expression and the following member-access dot or subscript
            bracket. It skips gaps containing comments or line breaks and access nodes with syntax errors, including
            errors in their child nodes. A valid nested access can still be checked in an invalid outer expression.
            Member accesses without an explicit base and subscript components in key paths are not checked.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let x = object.member",
            "let x = values[index]",
            "let x = object?.member",
            "let x = values?[index]",
            "let x = .member",
            "let x = 1.0",
            "let path = \\Container.member",
            "let path = \\Container .member",
            "let path = \\Container.member .name",
            "let path = \\Container.[ index ]",
            "let x = object /* comment */ .member",
            "let x = values /* comment */ [index]",
            "let x = object\n    .member",
            "let x = values\r\n    [index]",
            "let text = \"object .member values [index]\"",
            "let x = object .".asExample(excludeFromDocumentation: true),
            "let x = values [index + ]".asExample(excludeFromDocumentation: true),
            """
            let value = object
            #if DEBUG
                .foo
            #else
                .bar
            #endif
            """,
        ]),
        triggeringExamples: #examples([
            "let x = object↓ .member",
            "let x = values↓ [index]",
            "let x = object?↓ .member",
            "let x = values?↓ [index]",
            "let x = object!↓ .member",
            "let x = values!↓ [index]",
            "let x = tuple↓ .0",
            "let x = object↓\t.member",
            "let x = values↓ \t[index]",
            "let x = object↓ .member↓ [index]",
            "let x = values↓ [indices↓ [index]]",
            "let emoji = \"😀\"; let x = object↓ .member",
            "let text = \"\\(object↓ .member)\"".asExample(testWrappingInString: false),
            "let x = values [object↓ .member + ]".asExample(excludeFromDocumentation: true),
            "let x = object↓ .member +".asExample(excludeFromDocumentation: true),
            """
            #if DEBUG
            let value = object↓ .member
            #else
            let value = object.member
            #endif
            """,
        ])
    )
}

private extension NoSpaceBeforeMemberOrSubscriptRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: MemberAccessExprSyntax) {
            guard !node.hasError, let base = node.base, node.period.presence == .present else {
                return
            }
            checkGap(after: base, before: node.period)
        }

        override func visitPost(_ node: SubscriptCallExprSyntax) {
            guard !node.hasError, node.leftSquare.presence == .present else {
                return
            }
            checkGap(after: node.calledExpression, before: node.leftSquare)
        }

        private func checkGap(after base: ExprSyntax, before token: TokenSyntax) {
            let trivia = base.trailingTrivia + token.leadingTrivia
            guard !trivia.isEmpty, trivia.allSatisfy(\.isHorizontalWhitespace) else {
                return
            }
            violations.append(base.endPositionBeforeTrailingTrivia)
        }
    }
}
