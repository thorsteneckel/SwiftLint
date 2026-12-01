import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ForceUnwrapOptionalChainRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "force_unwrap_optional_chain",
        name: "Force Unwrap Optional Chain",
        description: "Avoid force unwrapping the grouped result of an optional chain; explicit casts are not checked",
        kind: .lint,
        nonTriggeringExamples: #examples([
            "let name = user?.name",
            "let name = user?.name ?? \"Unknown\"",
            "let name = user!.name",
            "let name = user?.name!",
            "let name = lookup(user?.id)!",
            "let value = (user?.name ?? fallback)!",
            "let value = (user?.name).optionalProperty!",
            "let value = ((user?.name).optionalProperty)!",
            "let value = (lookup(user?.id))!",
            "let value = (user?.id as Int?)!",
            "let value = (user?.id as? Int?)!",
            "let value = (user?.id as! Int??)!",
            "let value = (value: user?.name)!".asExample(excludeFromDocumentation: true),
            "let value = (user?.name,)!".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let name = (user?.name)↓!",
            "let name = ((user?.name))↓!",
            "let value = (user?.profile.name)↓!",
            "let value = (user?.lookup(id))↓!",
            "let value = (user?.items[0])↓!",
            "let value = (user?.lookup(other?.id))↓!",
            "let value = (user?.profile!.name)↓!",
            "let value = ((user?.name)?.count)↓!",
            "let value = ((user?.name)↓!)!",
            "let value = (user? /* comment */ .name)↓!",
            "let value = (try user?.load())↓!",
            "let value = (try? user?.load())↓!",
            "let value = (try! user?.load())↓!",
            "let value = (await user?.load())↓!",
            "let value = (try await user?.load())↓!",
        ])
    )
}

private extension ForceUnwrapOptionalChainRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ForceUnwrapExprSyntax) {
            guard let grouped = node.expression.as(TupleExprSyntax.self),
                  let expression = groupedExpression(grouped),
                  hasOptionalChain(expression, allowGrouping: true) else {
                return
            }
            violations.append(node.exclamationMark.positionAfterSkippingLeadingTrivia)
        }

        private func hasOptionalChain(_ expression: ExprSyntax, allowGrouping: Bool) -> Bool {
            if expression.is(OptionalChainingExprSyntax.self) {
                return true
            }
            if allowGrouping, let grouped = expression.as(TupleExprSyntax.self),
               let inner = groupedExpression(grouped) {
                return hasOptionalChain(inner, allowGrouping: true)
            }
            if let tryExpression = expression.as(TryExprSyntax.self) {
                return hasOptionalChain(tryExpression.expression, allowGrouping: allowGrouping)
            }
            if let awaitExpression = expression.as(AwaitExprSyntax.self) {
                return hasOptionalChain(awaitExpression.expression, allowGrouping: allowGrouping)
            }
            if let member = expression.as(MemberAccessExprSyntax.self), let base = member.base {
                return hasOptionalChain(base, allowGrouping: false)
            }
            if let call = expression.as(FunctionCallExprSyntax.self) {
                return hasOptionalChain(call.calledExpression, allowGrouping: false)
            }
            if let subscriptCall = expression.as(SubscriptCallExprSyntax.self) {
                return hasOptionalChain(subscriptCall.calledExpression, allowGrouping: false)
            }
            if let forceUnwrap = expression.as(ForceUnwrapExprSyntax.self) {
                return hasOptionalChain(forceUnwrap.expression, allowGrouping: false)
            }
            return false
        }

        private func groupedExpression(_ tuple: TupleExprSyntax) -> ExprSyntax? {
            guard let element = tuple.elements.onlyElement,
                  element.label == nil, element.colon == nil, element.trailingComma == nil else {
                return nil
            }
            return element.expression
        }
    }
}
