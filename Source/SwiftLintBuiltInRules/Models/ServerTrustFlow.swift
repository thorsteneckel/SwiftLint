import SwiftLintCore
import SwiftSyntax

/// Carries successful, same-object evaluations into the branches where their Boolean result is known.
struct ServerTrustFlow {
    let symbols: ServerTrustSymbols
    let challenge: TokenSyntax
    let reply: TokenSyntax?

    private struct State {
        var checked = Set<Int>()
        var review = false

        mutating func invalidate() {
            checked.removeAll()
            review = true
        }
    }

    func findings(in statements: CodeBlockItemListSyntax) -> [(TokenSyntax, Bool)] {
        scan(statements, from: State())
    }

    private func scan(_ statements: CodeBlockItemListSyntax, from initial: State) -> [(TokenSyntax, Bool)] {
        var state = initial
        var results = [(TokenSyntax, Bool)]()
        for item in statements {
            if let exit = item.item.as(ReturnStmtSyntax.self) {
                if let expression = exit.expression, let result = finding(at: expression, state: state) {
                    results.append(result)
                }
                break
            }
            if item.item.is(ThrowStmtSyntax.self) {
                break
            }
            if let guardStmt = item.item.as(GuardStmtSyntax.self) {
                let (success, failure) = branches(guardStmt.conditions, from: state)
                results += scan(guardStmt.body.statements, from: failure)
                state = success
            } else if let branch = item.item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self) {
                let outcome = check(branch, from: state)
                results += outcome.findings
                state = outcome.after
            } else if let call = item.item.as(FunctionCallExprSyntax.self) {
                if let result = finding(at: ExprSyntax(call), state: state) {
                    results.append(result)
                }
                state.invalidate()
            } else if !isSimpleBinding(item) {
                state.invalidate()
            }
        }
        return results
    }

    private func check(_ branch: IfExprSyntax, from state: State) -> (findings: [(TokenSyntax, Bool)], after: State) {
        let (success, failure) = branches(branch.conditions, from: state)
        var results = scan(branch.body.statements, from: success)
        if let other = branch.elseBody?.as(CodeBlockSyntax.self) {
            results += scan(other.statements, from: failure)
        } else if let nested = branch.elseBody?.as(IfExprSyntax.self) {
            results += check(nested, from: failure).findings
        } else if exits(branch.body) {
            return (results, failure)
        }
        var after = state
        after.invalidate()
        return (results, after)
    }

    private func finding(at expression: ExprSyntax, state: State) -> (TokenSyntax, Bool)? {
        guard let (id, token) = symbols.submission(expression, challenge: challenge, reply: reply),
              !state.checked.contains(id) else { return nil }
        return (token, state.review)
    }

    private func branches(_ conditions: ConditionElementListSyntax, from state: State) -> (State, State) {
        var success = state
        var failure = state
        for item in conditions {
            if let binding = item.condition.as(OptionalBindingConditionSyntax.self),
               let expression = binding.initializer?.value, expression.is(MemberAccessExprSyntax.self) ||
                expression.is(DeclReferenceExprSyntax.self) {
                continue
            }
            guard let expression = item.condition.as(ExprSyntax.self) else {
                success.invalidate()
                failure.invalidate()
                continue
            }
            let prefix = expression.as(PrefixOperatorExprSyntax.self)
            let inverted = prefix?.operator.text == "!"
            let test = inverted ? (prefix?.expression ?? expression) : expression
            guard let id = symbols.evaluatedTrust(test, challenge: challenge) else {
                success.invalidate()
                failure.invalidate()
                continue
            }
            if !inverted {
                success.checked.insert(id)
            } else if conditions.count == 1 {
                failure.checked.insert(id)
            }
        }
        return (success, failure)
    }

    private func exits(_ block: CodeBlockSyntax) -> Bool {
        guard let last = block.statements.last?.item else { return false }
        return last.is(ReturnStmtSyntax.self) || last.is(ThrowStmtSyntax.self)
    }

    private func isSimpleBinding(_ item: CodeBlockItemSyntax) -> Bool {
        guard let variable = item.item.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.tokenKind == .keyword(.let),
              variable.attributes.isEmpty, let binding = variable.bindings.onlyElement,
              let value = binding.initializer?.value else { return false }
        if value.is(DeclReferenceExprSyntax.self) {
            return true
        }
        return symbols.isCredentialCreation(value)
    }
}
