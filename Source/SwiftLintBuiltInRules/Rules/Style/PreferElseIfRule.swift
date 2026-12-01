import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct PreferElseIfRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_else_if",
        name: "Prefer Else If",
        description: "Prefer `else if` when an `else` block contains only an `if` statement",
        kind: .style,
        nonTriggeringExamples: #examples([
            "if a { foo() } else if b { bar() }",
            "if a { foo() } else if let value { use(value) }",
            "if a { foo() } else { bar() }",
            "if a { foo() } else { if b { bar() }; baz() }",
            "if a { foo() } else { prepare(); if b { bar() } }",
            "if a { foo() } else { label: if b { break label } }",
            """
            if a {
                foo()
            } else {
                #if DEBUG
                if b { bar() }
                #endif
            }
            """,
            """
            if a {
                foo()
            } else {
                if b { bar() }
                #if DEBUG
                log()
                #endif
            }
            """,
        ]),
        triggeringExamples: #examples([
            "if a { foo() } else { ↓if b { bar() } }",
            "if a { foo() } else { ↓if let value { use(value) } }",
            "if a { foo() } else { ↓if #available(macOS 14, *) { foo() } }",
            "if a { foo() } else { ↓if b { bar() }; }",
            "if a { foo() } else { /* before */ ↓if b { bar() } /* after */ }",
            "if a { foo() } else { ↓if b { bar() } else { baz() } }",
            "if a { foo() } else if b { bar() } else { ↓if c { baz() } }",
            "if a { foo() } else { ↓if b { bar() } else { ↓if c { baz() } } }",
            "let result = if a { 1 } else { ↓if b { 2 } else { 3 } }",
            """
            if a {
                foo()
            } else {
                // Explain the second condition.
                ↓if b { bar() }
            }
            """,
            """
            if a {
                foo()
            } else {
                ↓if b {
                    #if DEBUG
                    log()
                    #endif
                }
            }
            """,
        ])
    )
}

private extension PreferElseIfRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: IfExprSyntax) {
            guard let elseBody = node.elseBody?.as(CodeBlockSyntax.self),
                  let statement = elseBody.statements.onlyElement,
                  let nestedIf = statement.item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self) else {
                return
            }
            violations.append(nestedIf.ifKeyword.positionAfterSkippingLeadingTrivia)
        }
    }
}
