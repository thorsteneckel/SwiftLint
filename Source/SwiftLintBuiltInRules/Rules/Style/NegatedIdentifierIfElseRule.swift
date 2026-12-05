import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct NegatedIdentifierIfElseRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "negated_identifier_if_else",
        name: "Negated Identifier If Else",
        description: "Review a simple negated identifier in an if with an else block",
        rationale: """
            This optional project style reports an `if` whose only condition is the written prefix `!` directly
            applied to a simple identifier and which has an explicit `else` block. Neither an `else if` continuation
            nor an `if` followed by `else if` is checked. Parenthesized conditions, member accesses, calls, multiple
            conditions, optional bindings, and other operators are outside this narrow syntax check. Both statement
            and expression uses of `if` can be reported; all syntactically present conditional-compilation branches
            are inspected and macro output is not expanded.

            A negative condition may intentionally put an error or exceptional path first. The rule does not resolve
            the identifier, its type, or the `!` operator, infer side effects, or establish that a positive condition
            and exchanged branches would be equivalent. It does not change code or move comments. `superfluous_else`
            addresses a different property and can also report the same construct. Malformed `if` nodes are skipped.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "if ready { work() } else { wait() }",
            "if !ready { wait() }",
            "if !ready { wait() } else if other { work() }",
            "if ready { work() } else if !other { wait() } else { finish() }",
            "if !(ready) { wait() } else { work() }",
            "if !state.ready { wait() } else { work() }",
            "if !check() { wait() } else { work() }",
            "if !ready, enabled { work() } else { wait() }",
            "guard !ready else { return }",
            "let text = \"if !ready {} else {}\"",
        ]),
        triggeringExamples: #examples([
            "if ↓!ready { wait() } else { work() }",
            "if ↓!ready { /* explanation */ wait() } else { work() }",
            "let value = if ↓!ready { 1 } else { 2 }",
        ])
    )
}

private extension NegatedIdentifierIfElseRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: IfExprSyntax) {
            guard !node.hasError, !isElseIfContinuation(node),
                  node.elseBody?.as(CodeBlockSyntax.self) != nil,
                  let condition = node.conditions.onlyElement,
                  case let .expression(expression) = condition.condition,
                  let prefix = expression.as(PrefixOperatorExprSyntax.self),
                  prefix.operator.tokenKind == .prefixOperator("!"),
                  let reference = prefix.expression.as(DeclReferenceExprSyntax.self),
                  reference.argumentNames == nil, reference.baseName.presence == .present,
                  case .identifier = reference.baseName.tokenKind else { return }
            violations.append(prefix.operator.positionAfterSkippingLeadingTrivia)
        }

        private func isElseIfContinuation(_ node: IfExprSyntax) -> Bool {
            node.parent?.as(IfExprSyntax.self)?.elseBody?.as(IfExprSyntax.self)?.id == node.id
        }
    }
}
