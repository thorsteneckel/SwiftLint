import SwiftLintCore
import SwiftSyntax

/// A path is reportable only when every normal exit acknowledges the supplied key exactly once.
struct SSHHostKeyDecisionFlow {
    let recognizes: (FunctionCallExprSyntax) -> Bool
    let aliasesPromise: (ExprSyntax) -> Bool

    private enum Outcome {
        case unanswered, accepted, unknown
    }

    func acceptsAll(_ body: CodeBlockSyntax) -> Bool {
        scan(body.statements, continuedBy: .unanswered) == .accepted
    }

    private func scan(_ items: CodeBlockItemListSyntax, continuedBy continuation: Outcome) -> Outcome {
        var outcome = continuation
        for item in items.reversed() {
            if let exit = item.item.as(ReturnStmtSyntax.self) {
                if let call = exit.expression?.as(FunctionCallExprSyntax.self), recognizes(call) {
                    outcome = .accepted
                } else {
                    outcome = exit.expression == nil ? .unanswered : .unknown
                }
            } else if let call = item.item.as(FunctionCallExprSyntax.self), recognizes(call) {
                outcome = outcome == .unanswered ? .accepted : .unknown
            } else if let branch = item.item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self) {
                outcome = alternatives(branch, continuedBy: outcome)
            } else if let branch = item.item.as(GuardStmtSyntax.self), hasSimpleConditions(branch.conditions) {
                let other = scan(branch.body.statements, continuedBy: .unanswered)
                outcome = other == outcome ? outcome : .unknown
            } else if !isAlias(item) {
                outcome = .unknown
            }
        }
        return outcome
    }

    private func alternatives(_ branch: IfExprSyntax, continuedBy continuation: Outcome) -> Outcome {
        guard hasSimpleConditions(branch.conditions) else { return .unknown }
        let then = scan(branch.body.statements, continuedBy: continuation)
        let other: Outcome
        if let block = branch.elseBody?.as(CodeBlockSyntax.self) {
            other = scan(block.statements, continuedBy: continuation)
        } else if let alternative = branch.elseBody?.as(IfExprSyntax.self) {
            other = alternatives(alternative, continuedBy: continuation)
        } else {
            other = continuation
        }
        return then == other ? then : .unknown
    }

    private func hasSimpleConditions(_ conditions: ConditionElementListSyntax) -> Bool {
        guard let expression = conditions.onlyElement?.condition.as(ExprSyntax.self) else { return false }
        if expression.is(DeclReferenceExprSyntax.self) || expression.is(BooleanLiteralExprSyntax.self) {
            return true
        }
        let left: ExprSyntax
        let right: ExprSyntax
        let operation: ExprSyntax
        if let comparison = expression.as(InfixOperatorExprSyntax.self) {
            (left, operation, right) = (comparison.leftOperand, comparison.operator, comparison.rightOperand)
        } else if let list = expression.as(SequenceExprSyntax.self)?.elements, list.count == 3 {
            let parts = Array(list)
            (left, operation, right) = (parts[0], parts[1], parts[2])
        } else {
            return false
        }
        return left.is(DeclReferenceExprSyntax.self) && right.is(DeclReferenceExprSyntax.self) &&
            operation.as(BinaryOperatorExprSyntax.self).map { ["==", "!="].contains($0.operator.text) } == true
    }

    private func isAlias(_ item: CodeBlockItemSyntax) -> Bool {
        guard let variable = item.item.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
              variable.bindingSpecifier.tokenKind == .keyword(.let), let entry = variable.bindings.onlyElement,
              entry.pattern.is(IdentifierPatternSyntax.self), let value = entry.initializer?.value else { return false }
        return aliasesPromise(value)
    }
}
