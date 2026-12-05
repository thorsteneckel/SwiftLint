import SwiftLintCore
import SwiftSyntax

/// Follows a direct Security fill of one buffer through dominating success tests in the same function.
struct SecretRandomBufferStatus {
    private enum Evidence { case unverified, settled }

    let symbols: SecretRandomnessSymbols

    func unchecked(at reference: TokenSyntax) -> Bool {
        guard let buffer = symbols.offset(reference) else { return false }
        var proofs = Set<Int64>()
        var node = Syntax(reference)
        while let parent = node.parent {
            if let item = node.as(CodeBlockItemSyntax.self), let list = parent.as(CodeBlockItemListSyntax.self) {
                for prior in list.prefix(while: { $0.id != item.id }).reversed() {
                    if let decision = priorDecision(prior, reference: reference, buffer: buffer, proofs: &proofs) {
                        return decision == .unverified
                    }
                }
            } else if let block = node.as(CodeBlockSyntax.self), let branch = parent.as(IfExprSyntax.self) {
                if let result = check(branch.conditions, success: branch.body.id == block.id,
                                      buffer: buffer, proofs: &proofs) {
                    return result == .unverified
                }
            } else if parent.is(FunctionDeclSyntax.self) || parent.is(InitializerDeclSyntax.self) ||
                parent.is(ClosureExprSyntax.self) {
                break
            }
            node = parent
        }
        return false
    }

    private func priorDecision(
        _ prior: CodeBlockItemSyntax, reference: TokenSyntax, buffer: Int64, proofs: inout Set<Int64>
    ) -> Evidence? {
        if let branch = prior.item.as(GuardStmtSyntax.self) {
            if let result = check(branch.conditions, success: true, buffer: buffer, proofs: &proofs) {
                return result
            }
        } else if let branch = prior.item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self),
                  branch.elseBody == nil, let exit = branch.body.statements.last?.item,
                  exit.is(ReturnStmtSyntax.self) || exit.is(ThrowStmtSyntax.self) {
            if let result = check(branch.conditions, success: false, buffer: buffer, proofs: &proofs) {
                return result
            }
        } else if let variable = prior.item.as(VariableDeclSyntax.self), let item = variable.bindings.onlyElement,
                  let expr = item.initializer?.value, fills(expr, buffer: buffer) {
            guard variable.bindingSpecifier.tokenKind == .keyword(.let),
                  let name = item.pattern.as(IdentifierPatternSyntax.self)?.identifier else { return .unverified }
            return proofs.contains(Int64(name.positionAfterSkippingLeadingTrivia.utf8Offset)) ? .settled : .unverified
        } else if let expression = prior.item.as(ExprSyntax.self) {
            let assignment = expression.as(InfixOperatorExprSyntax.self)
            let isAssignment = assignment?.operator.is(AssignmentExprSyntax.self) == true
            let value = isAssignment ? assignment?.rightOperand : expression
            if let value, fills(value, buffer: buffer) {
                return .unverified
            }
        }
        let couldChangeBuffer = prior.tokens(viewMode: .sourceAccurate).contains { token in
            token.text == reference.text && symbols.offset(token) == buffer
        }
        return couldChangeBuffer ? .settled : nil
    }

    private func check(
        _ conditions: ConditionElementListSyntax, success: Bool, buffer: Int64, proofs: inout Set<Int64>
    ) -> Evidence? {
        guard let expression = conditions.onlyElement?.condition.as(InfixOperatorExprSyntax.self),
              let operation = expression.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              ["==", "!="].contains(operation.text), symbols.isStandardComparison(operation) else { return nil }
        let result: ExprSyntax
        if isSuccessCode(expression.rightOperand) {
            result = expression.leftOperand
        } else if isSuccessCode(expression.leftOperand) {
            result = expression.rightOperand
        } else {
            return nil
        }
        let valid = success == (operation.text == "==")
        if fills(result, buffer: buffer) {
            return valid ? .settled : .unverified
        }
        if valid, let name = result.as(DeclReferenceExprSyntax.self)?.baseName, let offset = symbols.offset(name) {
            proofs.insert(offset)
        }
        return nil
    }

    private func isSuccessCode(_ expr: ExprSyntax) -> Bool {
        if expr.as(IntegerLiteralExprSyntax.self)?.literal.text == "0" {
            return true
        }
        guard let name = expr.lastToken(viewMode: .sourceAccurate), name.text == "errSecSuccess" else { return false }
        return symbols.system(name, "c:@Ea@errSecSuccess@errSecSuccess")
    }

    private func fills(_ expression: ExprSyntax, buffer: Int64) -> Bool {
        guard let call = expression.as(FunctionCallExprSyntax.self), call.arguments.count == 3,
              let name = call.calledExpression.lastToken(viewMode: .sourceAccurate), name.text == "SecRandomCopyBytes",
              let out = call.arguments.last?.expression.as(InOutExprSyntax.self),
              let variable = out.expression.as(DeclReferenceExprSyntax.self)?.baseName,
              symbols.offset(variable) == buffer else { return false }
        return symbols.system(name, "c:@F@SecRandomCopyBytes")
    }
}
