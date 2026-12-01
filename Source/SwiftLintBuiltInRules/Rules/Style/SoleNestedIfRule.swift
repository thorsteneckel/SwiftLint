import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct SoleNestedIfRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "sole_nested_if",
        name: "Sole Nested If",
        description: "Consider combining a sole nested if with its enclosing condition",
        rationale: """
            This rule identifies an if statement without an else whose only body item is another if statement
            without an else. Swift condition lists can express several sequential conditions, including optional
            bindings and availability checks, in their original evaluation order. The rule only suggests review:
            changing scopes, comments, labels, or conditional compilation can change the meaning of a rewrite.

            A result builder can transform nested conditions differently from a combined condition. Enclosing
            declarations with an attribute whose name ends in Builder are skipped as a conservative heuristic.
            Nested functions and closures assigned directly to variables are checked in their own context.
            Builder contexts inferred from a closure argument or an attribute with another name cannot be reliably
            recognized using syntax alone and may still be reported. Disable the rule locally where needed. No
            automatic correction is provided.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "if outer, inner { work() }",
            "if outer { work() }",
            "if outer { if inner { work() } else { fallback() } }",
            "if outer { if inner { work() } } else { fallback() }",
            "if outer { prepare(); if inner { work() } }",
            "if outer { if inner { work() }; finish() }",
            "outer: if outer { if inner { break outer } }",
            "if outer { inner: if inner { break inner } }",
            "if outer { #if DEBUG\nif inner { work() }\n#endif\n}",
            "@ViewBuilder func content() -> some View { if outer { if inner { Text(\"Hello\") } } }",
            "@SwiftUI.ViewBuilder var body: some View { if outer { if inner { Text(\"Hello\") } } }",
            "@ViewBuilder func content() { let helper = { @ViewBuilder in if outer { if inner { Text(\"A\") } } } }"
                .asExample(excludeFromDocumentation: true),
            """
            @ViewBuilder func content() {
                let helper = {
                    @ViewBuilder func local() { if outer { if inner { Text("A") } } }
                }
            }
            """.asExample(excludeFromDocumentation: true),
            "if outer { if inner { work(".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "if outer { ↓if inner { work() } }",
            "if outer { /* note */ ↓if inner { work() } /* end */ }",
            "if let first { ↓if let second { work(first, second) } }",
            "if case let .some(value) = optional { ↓if value > 0 { work(value) } }",
            "if #available(macOS 14, *) { ↓if condition { work() } }",
            "if first { ↓if second { ↓if third { work() } } }",
            "if outer { ↓if inner { #if DEBUG\nwork()\n#endif\n} }",
            "if outer {} else if second { ↓if third { work() } }",
            "let closure = { if outer { ↓if inner { work() } } }",
            "@ViewBuilder func content() { let helper = { if outer { ↓if inner { work() } } } }",
            """
            @ViewBuilder func content() {
                let helper = {
                    func local() { if outer { ↓if inner { work() } } }
                }
            }
            """,
            "let emoji = \"😀\"; if outer { ↓if inner { work() } }",
            """
            if outer {
                // Explain the second condition.
                ↓if inner {
                    work()
                }
            }
            """,
        ])
    )
}

private extension SoleNestedIfRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: IfExprSyntax) {
            guard !node.hasError, node.elseBody == nil,
                  isStatementOrElseIf(node),
                  node.parent?.parent?.as(LabeledStmtSyntax.self) == nil,
                  !isInAttributedBuilder(node),
                  let statement = node.body.statements.onlyElement,
                  let nestedIf = statement.item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self),
                  nestedIf.elseBody == nil else {
                return
            }
            violations.append(nestedIf.ifKeyword.positionAfterSkippingLeadingTrivia)
        }

        private func isStatementOrElseIf(_ node: IfExprSyntax) -> Bool {
            if node.parent?.as(ExpressionStmtSyntax.self) != nil {
                return true
            }
            return node.parent?.as(IfExprSyntax.self)?.elseBody?.as(IfExprSyntax.self)?.id == node.id
        }

        private func isInAttributedBuilder(_ node: IfExprSyntax) -> Bool {
            var ancestor = Syntax(node).parent
            while let current = ancestor {
                if let closure = current.as(ClosureExprSyntax.self) {
                    if let signature = closure.signature, containsBuilder(signature.attributes) {
                        return true
                    }
                    if closure.parent?.is(InitializerClauseSyntax.self) == true {
                        return false
                    }
                }
                if let function = current.as(FunctionDeclSyntax.self) {
                    return containsBuilder(function.attributes)
                }
                if let initializer = current.as(InitializerDeclSyntax.self) {
                    return containsBuilder(initializer.attributes)
                }
                if let deinitializer = current.as(DeinitializerDeclSyntax.self) {
                    return containsBuilder(deinitializer.attributes)
                }
                if let subscriptDecl = current.as(SubscriptDeclSyntax.self) {
                    return containsBuilder(subscriptDecl.attributes)
                }
                if let property = current.as(VariableDeclSyntax.self), containsBuilder(property.attributes) {
                    return true
                }
                if let accessor = current.as(AccessorDeclSyntax.self), containsBuilder(accessor.attributes) {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }

        private func containsBuilder(_ attributes: AttributeListSyntax) -> Bool {
            attributes.contains { attribute in
                attribute.as(AttributeSyntax.self)?.attributeName.trimmedDescription.hasSuffix("Builder") == true
            }
        }
    }
}
