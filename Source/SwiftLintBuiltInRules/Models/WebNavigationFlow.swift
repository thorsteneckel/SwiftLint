import SwiftLintCore
import SwiftSyntax

/// Follows only decisions determined for an external action whose request URL has the canonical script scheme.
struct WebNavigationFlow {
    let symbols: WebNavigationSymbols
    let decision: WebNavigationSymbols.Decision

    private enum Result { case allowed(TokenSyntax), stop, proceed }
    private enum Truth { case matches, differs, unknown }

    func allowed(in body: CodeBlockItemListSyntax) -> TokenSyntax? {
        if case let .allowed(token) = scan(body) {
            return token
        }
        return nil
    }

    private func scan(_ body: CodeBlockItemListSyntax) -> Result {
        for item in body {
            let result = statement(item)
            if case .proceed = result {
                continue
            }
            return result
        }
        return .proceed
    }

    private func statement(_ item: CodeBlockItemSyntax) -> Result {
        if let branch = item.item.as(GuardStmtSyntax.self) {
            switch truth(branch.conditions) {
            case .matches: return .proceed
            case .differs: return scan(branch.body.statements)
            case .unknown: return .stop
            }
        }
        if let branch = item.item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self) {
            return branchResult(branch)
        }
        if let exit = item.item.as(ReturnStmtSyntax.self) {
            guard let expr = exit.expression else { return .stop }
            return submission(expr)
        }
        if let expression = item.item.as(ExprSyntax.self) {
            return submission(expression)
        }
        if let variable = item.item.as(VariableDeclSyntax.self), variable.bindingSpecifier.tokenKind == .keyword(.let),
           let value = variable.bindings.onlyElement?.initializer?.value,
           symbols.projection(value, action: decision.action) != nil || symbols.literal(value) != nil ||
            strings(value) != nil {
            return .proceed
        }
        return .stop
    }

    private func branchResult(_ branch: IfExprSyntax) -> Result {
        switch truth(branch.conditions) {
        case .matches:
            return scan(branch.body.statements)
        case .differs:
            if let other = branch.elseBody?.as(CodeBlockSyntax.self) {
                return scan(other.statements)
            }
            if let next = branch.elseBody?.as(IfExprSyntax.self) {
                return branchResult(next)
            }
            return .proceed
        case .unknown:
            return .stop
        }
    }

    private func submission(_ expression: ExprSyntax) -> Result {
        let policy: ExprSyntax
        if decision.reply != nil {
            guard let call = expression.as(FunctionCallExprSyntax.self),
                  let value = symbols.replyValue(call, decision: decision)
            else { return .stop }
            policy = value
        } else {
            policy = expression
        }
        guard let (name, token) = symbols.policy(policy), name == "allow" else { return .stop }
        return .allowed(token)
    }

    private func truth(_ conditions: ConditionElementListSyntax) -> Truth {
        for item in conditions {
            if let binding = item.condition.as(OptionalBindingConditionSyntax.self),
               let initial = binding.initializer?.value, symbols.projection(initial, action: decision.action) != nil {
                continue
            }
            guard let expr = item.condition.as(ExprSyntax.self) else { return .unknown }
            switch truth(expr) {
            case .matches: continue
            case .differs: return .differs
            case .unknown: return .unknown
            }
        }
        return .matches
    }

    private func truth(_ expression: ExprSyntax) -> Truth {
        if let value = expression.as(BooleanLiteralExprSyntax.self) {
            return value.literal.tokenKind == .keyword(.true) ? .matches : .differs
        }
        if let infix = expression.as(InfixOperatorExprSyntax.self),
           let token = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator,
           ["==", "!="].contains(token.text), symbols.swiftSymbol(token) != nil {
            let literal: String?
            if symbols.projection(infix.leftOperand, action: decision.action) == .scheme {
                literal = symbols.literal(infix.rightOperand)
            } else if symbols.projection(infix.rightOperand, action: decision.action) == .scheme {
                literal = symbols.literal(infix.leftOperand)
            } else {
                return .unknown
            }
            guard let literal else { return .unknown }
            return (literal == "javascript") == (token.text == "==") ? .matches : .differs
        }
        guard let call = expression.as(FunctionCallExprSyntax.self), let arg = call.arguments.onlyElement,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "contains",
              symbols.swiftSymbol(member.declName.baseName) != nil, let base = member.base, let entries = strings(base),
              symbols.projection(arg.expression, action: decision.action) == .scheme else { return .unknown }
        return entries.contains("javascript") ? .matches : .differs
    }

    private func strings(_ expression: ExprSyntax) -> [String]? {
        guard let array = symbols.value(expression).as(ArrayExprSyntax.self) else { return nil }
        let values = array.elements.compactMap { symbols.literal($0.expression) }
        return values.count == array.elements.count ? values : nil
    }
}
