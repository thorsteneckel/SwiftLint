import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ConstantBooleanConditionRule: Rule {
    var configuration = ConstantBooleanConditionConfiguration()

    static let description = RuleDescription(
        identifier: "constant_boolean_condition",
        name: "Constant Boolean Condition",
        description: "Avoid provably constant Boolean conditions in if and guard statements",
        rationale: """
            A constant Boolean condition in an `if` or `guard` can obscure unreachable or unconditional code.
            This opt-in rule checks each comma-separated condition independently, including literals wrapped in
            parentheses. It can also evaluate nested ternary expressions when every selected condition and result
            is known. A constant component does not imply that the entire comma-separated condition is constant.
            Unknown ternary selectors remain unreported even when both branches look the same. The rule does not
            evaluate operators, bindings, variables, macros, calls, casts, or other expressions. The optional
            `checks_while_false` setting also reports a `while` whose only condition is the literal `false`,
            including parentheses. It defaults to `false` and leaves `while true`, comma-separated conditions,
            ternary conditions, and `repeat` loops unchanged. Conditional-compilation directives themselves are
            outside the rule's scope; runtime conditions within their branches are still checked syntactically.
            Constructs with syntax errors are skipped.

            Intentional constant conditions in tests or other files are not identified automatically. Use a
            SwiftLint disable command or file exclusions where appropriate. This rule does not correct code.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "if enabled {}",
            "if enabled == true {}",
            "if true && enabled {}",
            "if enabled || true {}",
            "if !false {}",
            "if case true = flag {}",
            "if #available(macOS 14, *) {}",
            "if flag ? true : true {}",
            "if true ? flag : false {}",
            "if false ? true : flag {}",
            "if true ? sideEffect() : true {}",
            "if true ? true : flag && other {}",
            "if true ? true : flag <~> other {}",
            "if (true ? false : true) == false {}",
            "if ({ true }()) {}",
            "if true ? false : {}".asExample(excludeFromDocumentation: true),
            "if let value = optional, value.isEmpty {}",
            "guard let value = optional, value.isEmpty else { return }",
            "while true { break }",
            "while false {}",
            "while true { break }".asExample(configuration: ["checks_while_false": true]),
            "repeat {} while false".asExample(configuration: ["checks_while_false": true]),
            "#if DEBUG\nlet value = true\n#endif",
            "let text = \"if true {}\"",
            "// if false {}",
        ]),
        triggeringExamples: #examples([
            "if ↓true {}",
            "if ↓false {}",
            "if ((↓true)) {}",
            "if enabled, ↓false {}",
            "if ↓true, ↓false {}",
            "if let value = optional, (↓true) { print(value) }",
            "guard ↓false else { return }",
            "guard (↓true), let value = optional else { return }",
            "if (↓true ? false : true) {}",
            "if ↓false ? flag : true {}",
            "if ↓true ? false : flag {}",
            "if ↓true ? true : sideEffect() {}",
            "if ↓false ? sideEffect() : true {}",
            "if ↓false ? flag : true ? true : false {}",
            "if (↓(true) ? false : true) {}",
            "if ↓true ? (false ? true : false) : true {}",
            "if ↓false ? flag : (true ? false : true) {}",
            "guard (↓true ? false : true) else { return }",
            "#if DEBUG\nif ↓true {}\n#endif",
            "if enabled {} else if ↓false {}",
            "while ↓false {}".asExample(configuration: ["checks_while_false": true]),
            "while ((↓false)) {}".asExample(configuration: ["checks_while_false": true]),
        ])
    )
}

private extension ConstantBooleanConditionRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: IfExprSyntax) {
            guard !node.hasError else { return }
            check(node.conditions)
        }

        override func visitPost(_ node: GuardStmtSyntax) {
            guard !node.hasError else { return }
            check(node.conditions)
        }

        override func visitPost(_ node: WhileStmtSyntax) {
            guard configuration.checksWhileFalse, !node.hasError, let condition = node.conditions.onlyElement,
                  let expression = condition.condition.as(ExprSyntax.self),
                  let literal = ungroup(expression).as(BooleanLiteralExprSyntax.self),
                  literal.literal.tokenKind == .keyword(.false) else { return }
            violations.append(literal.positionAfterSkippingLeadingTrivia)
        }

        private func check(_ conditions: ConditionElementListSyntax) {
            for condition in conditions {
                guard let expression = condition.condition.as(ExprSyntax.self),
                      knownBoolean(in: expression) != nil else {
                    continue
                }
                violations.append(ungroup(expression).positionAfterSkippingLeadingTrivia)
            }
        }

        private func ungroup(_ expression: ExprSyntax) -> ExprSyntax {
            var current = expression
            while let grouped = current.as(TupleExprSyntax.self), grouped.elements.count == 1,
                  let element = grouped.elements.first, element.label == nil, element.trailingComma == nil {
                current = element.expression
            }
            return current
        }

        // nil means the value cannot be proven from syntax.
        // swiftlint:disable:next discouraged_optional_boolean
        private func knownBoolean(in expression: ExprSyntax) -> Bool? {
            guard !expression.hasError else { return nil }
            let expression = ungroup(expression)
            if let literal = expression.as(BooleanLiteralExprSyntax.self) {
                return literal.literal.tokenKind == .keyword(.true)
            }
            guard let sequence = expression.as(SequenceExprSyntax.self) else { return nil }
            let elements = Array(sequence.elements)
            guard elements.count >= 3, !elements.count.isMultiple(of: 2),
                  stride(from: 1, to: elements.count, by: 2).allSatisfy({
                      elements[$0].is(UnresolvedTernaryExprSyntax.self)
                  }) else {
                return nil
            }
            return knownTernary(elements, from: 0)
        }

        // swiftlint:disable:next discouraged_optional_boolean
        private func knownTernary(_ elements: [ExprSyntax], from index: Int) -> Bool? {
            guard let selector = knownBoolean(in: elements[index]) else { return nil }
            guard index + 1 < elements.count,
                  let ternary = elements[index + 1].as(UnresolvedTernaryExprSyntax.self) else {
                return selector
            }
            return selector ? knownBoolean(in: ternary.thenExpression) : knownTernary(elements, from: index + 2)
        }
    }
}
