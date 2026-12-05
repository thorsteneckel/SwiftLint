import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ExplicitEmptyClosureParametersRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "explicit_empty_closure_parameters",
        name: "Explicit Empty Closure Parameters",
        description: "Review explicit empty parameter lists in closure signatures",
        rationale: """
            A closure whose signature consists only of `() in` may be more concise without an explicit signature.
            This optional style check reports the empty parameter list for review; it does not offer a correction.
            An explicit parameter list can affect contextual type inference or overload resolution, so removing it
            is not always equivalent. Signatures with capture lists, attributes, effects or explicit return types
            are left alone. Closures with syntax errors are skipped. Comments are not modified.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let action = { work() }",
            "let action = { value in work(value) }",
            "let action = { (value: Int) in work(value) }",
            "let action = { [weak owner] in owner?.work() }",
            "let action = { [weak owner] () in owner?.work() }",
            "let action = { () -> Int in 1 }",
            "let action = { () async in await work() }",
            "let action = { @MainActor () in work() }",
            "let action = { ( in work() }".asExample(excludeFromDocumentation: true),
            "let action = { () in work(".asExample(excludeFromDocumentation: true),
            "let action = { () in work()".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let action = { ↓() in work() }",
            "let action: () -> Void = { ↓( ) in work() }",
            "perform { ↓() in\n    work()\n}",
            "let action = { ↓(/* explanation */) in work() }",
            "let action = { ↓() in let nested = { ↓() in work() }; nested() }",
        ])
    )
}

private extension ExplicitEmptyClosureParametersRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ClosureSignatureSyntax) {
            guard let closure = node.parent?.as(ClosureExprSyntax.self), !closure.hasError,
                  node.attributes.isEmpty, node.capture == nil,
                  node.effectSpecifiers == nil, node.returnClause == nil,
                  let clause = node.parameterClause?.as(ClosureParameterClauseSyntax.self),
                  clause.parameters.isEmpty, clause.leftParen.presence == .present,
                  clause.rightParen.presence == .present, node.inKeyword.presence == .present else {
                return
            }
            violations.append(clause.positionAfterSkippingLeadingTrivia)
        }
    }
}
