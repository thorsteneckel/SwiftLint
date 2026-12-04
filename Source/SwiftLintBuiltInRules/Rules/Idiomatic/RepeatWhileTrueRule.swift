import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct RepeatWhileTrueRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "repeat_while_true",
        name: "Repeat While True",
        description: "Use `while true` to express a loop with a literal, always-true condition.",
        rationale: """
            A reader normally chooses `repeat` when the condition needs to be evaluated after the first \
            iteration. If that condition is the literal `true`, the loop has no conditional exit and \
            `while true` makes that intent clear before the body.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "while true { processEvents() }",
            "repeat { processEvent() } while hasMoreEvents()",
            "repeat { work() } while false",
            "repeat { work() } while shouldRepeat && true",
            "repeat { work() } while (true, false).0",
            "let enabled = true; repeat { work() } while enabled",
        ]),
        triggeringExamples: #examples([
            "↓repeat { processEvents() } while true",
            "outer: ↓repeat { if done { break outer } } while true",
            "↓repeat { if skip { continue } } while ((true))",
            "↓repeat { work() } while (/* always */ true)",
        ])
    )
}

private extension RepeatWhileTrueRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: RepeatStmtSyntax) {
            var condition = node.condition
            while let tuple = condition.as(TupleExprSyntax.self),
                  let element = tuple.elements.onlyElement,
                  element.label == nil, element.trailingComma == nil {
                condition = element.expression
            }
            if condition.as(BooleanLiteralExprSyntax.self)?.literal.tokenKind == .keyword(.true) {
                violations.append(node.repeatKeyword.positionAfterSkippingLeadingTrivia)
            }
        }
    }
}
