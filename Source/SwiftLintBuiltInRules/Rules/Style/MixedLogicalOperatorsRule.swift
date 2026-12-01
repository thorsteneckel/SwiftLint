import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(foldExpressions: true, optIn: true)
struct MixedLogicalOperatorsRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "mixed_logical_operators",
        name: "Mixed Logical Operators",
        description: "Use parentheses to make the grouping of mixed `&&` and `||` operators explicit",
        rationale: """
            In Swift, `&&` binds more tightly than `||`. Parentheses make that grouping visible without changing it.
            This rule checks unparenthesized combinations of these two operators. It does not check compilation
            conditions or expressions whose grouping depends on an unknown operator.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let result = a || (b && c)",
            "let result = (a && b) || c",
            "let result = (a || b) && c",
            "let result = a || ((b && c))",
            "let result = a && b && c",
            "let result = a || b || c",
            "let result = a || check(b && c)",
            "let result = a || { b && c }()",
            "let result = a || (b ?? c)",
            "let text = \"a || b && c\"",
            "let result = a || b && c <+> d",
            "let result = a || b <+> c && d",
            "#if A || B && C\nlet value = 1\n#endif",
        ]),
        triggeringExamples: #examples([
            "let result = a || b ↓&& c",
            "let result = a ↓&& b || c",
            "let result = a ↓&& b || c ↓&& d",
            "let result = a || b && c ↓&& d",
            "let result = a || b ↓&& c || d",
            "if a || b ↓&& c { work() }",
            "let result = a || b ↓&& c ? one : two",
            "let result = a || b /* reason */ ↓&& c",
            """
            let result = a ||
                b ↓&& c
            """,
            """
            #if A
            let result = a || b ↓&& c
            #endif
            """,
        ])
    )
}

private extension MixedLogicalOperatorsRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private let knownOperators: Set<String> = [
            "&&",
            "||",
            "??",
            "==",
            "!=",
            "===",
            "!==",
            "<",
            "<=",
            ">",
            ">=",
            "~=",
            "+",
            "-",
            "*",
            "/",
            "%",
            "&",
            "|",
            "^",
            "&+",
            "&-",
            "&*",
            "<<",
            ">>",
            "&<<",
            "&>>",
            "...",
            "..<",
        ]

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard operatorText(node) == "||" else {
                return
            }
            let root = outermostInfixExpression(node)
            guard !isCompilationCondition(root), containsOnlyKnownOperators(ExprSyntax(root)) else {
                return
            }

            for operand in [node.leftOperand, node.rightOperand] {
                guard let conjunction = operand.as(InfixOperatorExprSyntax.self),
                      let binaryOperator = conjunction.operator.as(BinaryOperatorExprSyntax.self),
                      binaryOperator.operator.text == "&&" else {
                    continue
                }
                violations.append(binaryOperator.operator.positionAfterSkippingLeadingTrivia)
            }
        }

        private func outermostInfixExpression(_ node: InfixOperatorExprSyntax) -> InfixOperatorExprSyntax {
            var root = node
            while let parent = root.parent?.as(InfixOperatorExprSyntax.self) {
                root = parent
            }
            return root
        }

        private func containsOnlyKnownOperators(_ expression: ExprSyntax) -> Bool {
            if expression.is(SequenceExprSyntax.self) {
                return false
            }
            guard let infix = expression.as(InfixOperatorExprSyntax.self) else {
                return true
            }
            guard let binaryOperator = operatorText(infix), knownOperators.contains(binaryOperator) else {
                return false
            }
            return containsOnlyKnownOperators(infix.leftOperand) && containsOnlyKnownOperators(infix.rightOperand)
        }

        private func operatorText(_ node: InfixOperatorExprSyntax) -> String? {
            node.operator.as(BinaryOperatorExprSyntax.self)?.operator.text
        }

        private func isCompilationCondition(_ node: InfixOperatorExprSyntax) -> Bool {
            var current = Syntax(node)
            while let parent = current.parent {
                if parent.is(IfConfigClauseSyntax.self), current.keyPathInParent == \IfConfigClauseSyntax.condition {
                    return true
                }
                current = parent
            }
            return false
        }
    }
}
