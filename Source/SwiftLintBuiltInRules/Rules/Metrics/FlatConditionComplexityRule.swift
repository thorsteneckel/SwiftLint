import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct FlatConditionComplexityRule: Rule {
    var configuration = SeverityLevelsConfiguration<Self>(warning: 3)

    private static let smallLimit = ["warning": 2]

    static let description = RuleDescription(
        identifier: "flat_condition_complexity",
        name: "Flat Condition Complexity",
        description: "Limit the number of flat terms in an if, guard, or while condition",
        rationale: """
            This optional syntax metric counts each comma-separated condition element as one term, plus one for
            each top-level written `&&` or `||` within an expression element. An optional binding, pattern match,
            or availability check counts as one element; its initializer or arguments are not traversed. Parenthesized
            expressions, function arguments, closures and macro expressions are opaque terms. The metric therefore
            measures the written outer structure, not the total number of Boolean subexpressions.

            The check applies to `if`, `guard` and `while`, including syntactic `else if` conditions independently;
            `repeat while` and compilation conditions are excluded. Conditions with syntax errors and conditions
            inside macros, attributed declarations or attributed closure signatures are skipped. Unexpanded macros,
            conditional compilation and overloaded operators are not semantically resolved; compilation branches
            are inspected as written. The warning limit of three is an uncalibrated project proposal. Findings occur
            above the configured warning or error limit. `mixed_logical_operators` may also report the same condition
            for a different style concern. No correction is offered.
            """,
        kind: .metrics,
        nonTriggeringExamples: #examples([
            "if a && b && c {}",
            "if (a && b && c) && d {}".asExample(configuration: Self.smallLimit),
            "if check(a && b && c) && d {}".asExample(configuration: Self.smallLimit),
            "if let item = value, item.isReady {}".asExample(configuration: Self.smallLimit),
            "#if A && B && C\nlet value = 1\n#endif".asExample(configuration: Self.smallLimit),
            "@MainActor func f() { if a && b && c {} }".asExample(configuration: Self.smallLimit),
        ]),
        triggeringExamples: #examples([
            "↓if a && b && c && d {}",
            "↓if a && b || c {}".asExample(configuration: Self.smallLimit),
            "↓if let item = value, item.isReady && enabled {}".asExample(configuration: Self.smallLimit),
            "↓guard a, b, c else { return }".asExample(configuration: Self.smallLimit),
            "↓while a && b && c {}".asExample(configuration: Self.smallLimit),
            "if a {} else ↓if b && c && d {}".asExample(configuration: Self.smallLimit),
        ])
    )
}

private extension FlatConditionComplexityRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: IfExprSyntax) {
            check(node.conditions, token: node.ifKeyword, context: node)
        }

        override func visitPost(_ node: GuardStmtSyntax) {
            check(node.conditions, token: node.guardKeyword, context: node)
        }

        override func visitPost(_ node: WhileStmtSyntax) {
            check(node.conditions, token: node.whileKeyword, context: node)
        }

        private func check(
            _ conditions: ConditionElementListSyntax,
            token: TokenSyntax,
            context: some SyntaxProtocol
        ) {
            guard !conditions.hasError, token.presence == .present, !hasExcludedAncestor(context) else { return }
            let count = conditions.reduce(0) { total, condition in
                total + flatTerms(in: condition)
            }
            for parameter in configuration.params where count > parameter.value {
                violations.append(ReasonedRuleViolation(
                    position: token.positionAfterSkippingLeadingTrivia,
                    reason: "Condition has \(count) flat terms; the limit is \(parameter.value)",
                    severity: parameter.severity
                ))
                return
            }
        }

        private func flatTerms(in condition: ConditionElementSyntax) -> Int {
            guard let expression = condition.condition.as(ExprSyntax.self),
                  let sequence = expression.as(SequenceExprSyntax.self) else { return 1 }
            return 1 + sequence.elements.reduce(0) { count, element in
                guard let operation = element.as(BinaryOperatorExprSyntax.self),
                      ["&&", "||"].contains(operation.operator.text) else { return count }
                return count + 1
            }
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) {
                    return true
                }
                if let declaration = current.asProtocol((any WithAttributesSyntax).self),
                   !declaration.attributes.isEmpty {
                    return true
                }
                if let closure = current.as(ClosureExprSyntax.self),
                   let signature = closure.signature, !signature.attributes.isEmpty {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
