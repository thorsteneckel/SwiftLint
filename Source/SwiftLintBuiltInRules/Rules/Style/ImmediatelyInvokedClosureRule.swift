import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ImmediatelyInvokedClosureRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "immediately_invoked_closure",
        name: "Immediately Invoked Closure",
        description: "Review closures that are created and immediately invoked",
        rationale: """
            An immediately invoked closure can encapsulate setup, lifetime, captures, isolation, or control flow.
            This optional advisory reports explicit closure literals called directly, including closures with
            arguments, captures, multiple statements, and property or global initializers. Parentheses around the
            closure and trailing closure arguments are supported. Calls to named closures or through member access
            are not checked. Macro and attributed contexts, including such syntax inside the closure, are skipped.

            A closure can be intentional: removing it can change scope, evaluation, type inference, ownership,
            isolation, overload resolution, or side effects. The rule does not establish semantic equivalence or
            provide an automatic correction; each finding requires human review.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let closure = { 1 }",
            "let value = closure()",
            "func f() { let x = #example({ 1 }()) }",
            "@Example func f() { let x = { 1 }() }",
            "let x = { @MainActor in 1 }()",
            "let x = { #example() }()",
            "func f() { let x = { 1 }(".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "func f() { let x = ↓{ 1 }() }",
            "func f() { let x = ↓({ 1 })() }",
            "let x = ↓(({ 1 }))()",
            "struct S { let x = ↓{ 1 }() }",
            "let x = ↓{ () in 1 }()",
            "let x = ↓{ [value] in value }()",
            "let x = ↓({ (value: Int) in value + 1 })(4)",
            "let x = ↓{ let value = 1; return value }()",
            "let x = ↓{ /* intentional */ 1 }()",
            "let x = ↓({ (work: () -> Int) in work() }) { 1 }",
            "func f() { let emoji = \"😀\"; let x = ↓{ 1 }() }"
                .asExample(testWrappingInString: false),
        ])
    )
}

private extension ImmediatelyInvokedClosureRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, let closure = directClosure(node.calledExpression), !closure.hasError,
                  !isInsideExcludedContext(node), !hasExcludedContent(closure) else { return }
            violations.append(node.calledExpression.positionAfterSkippingLeadingTrivia)
        }

        private func directClosure(_ expression: ExprSyntax) -> ClosureExprSyntax? {
            var current = expression
            while let tuple = current.as(TupleExprSyntax.self) {
                guard !tuple.hasError, tuple.leftParen.presence == .present, tuple.rightParen.presence == .present,
                      tuple.elements.count == 1, let element = tuple.elements.first,
                      element.label == nil, element.trailingComma == nil else { return nil }
                current = element.expression
            }
            return current.as(ClosureExprSyntax.self)
        }

        private func hasExcludedContent(_ closure: ClosureExprSyntax) -> Bool {
            let scanner = ExcludedContentVisitor(viewMode: .sourceAccurate)
            scanner.walk(closure)
            return scanner.found
        }

        private func isInsideExcludedContext(_ node: some SyntaxProtocol) -> Bool {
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

    final class ExcludedContentVisitor: SyntaxVisitor {
        private(set) var found = false

        override func visit(_: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
            found = true
            return .skipChildren
        }

        override func visit(_: MacroExpansionDeclSyntax) -> SyntaxVisitorContinueKind {
            found = true
            return .skipChildren
        }

        override func visit(_: AttributeSyntax) -> SyntaxVisitorContinueKind {
            found = true
            return .skipChildren
        }
    }
}
