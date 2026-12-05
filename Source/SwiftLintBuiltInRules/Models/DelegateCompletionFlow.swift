import SwiftSyntax

/// Tracks callback invocations on normal exits, including registrations through a straight-line defer.
struct DelegateCompletionFlow {
    let handler: TokenSyntax
    let symbols: DelegateCompletionSymbols

    struct Finding {
        let token: TokenSyntax
        let missing: Bool
    }

    func findings(in body: CodeBlockSyntax) -> [Finding] {
        var positions = Set<Int>()
        return block(body.statements, from: Route()).compactMap { route in
            let finding: Finding
            if !route.called {
                finding = Finding(token: route.exit ?? body.rightBrace, missing: true)
            } else if let duplicate = route.duplicate {
                finding = Finding(token: duplicate, missing: false)
            } else {
                return nil
            }
            let offset = finding.token.positionAfterSkippingLeadingTrivia.utf8Offset
            return positions.insert(offset).inserted ? finding : nil
        }
    }

    private enum Branch {
        case unconditional
        case unknown
        case immutable(Int, Bool)
    }

    private struct Route {
        var called = false
        var duplicate: TokenSyntax?
        var exit: TokenSyntax?
        var branch: Branch = .unconditional

        func taking(_ value: Bool, for predicate: DelegateCompletionPredicate) -> Self? {
            var next = self
            switch (predicate, branch) {
            case let (.constant(result), _):
                return value == result ? self : nil
            case (.unknown, .unconditional):
                next.branch = .unknown
            case let (.immutable(offset, negated), .unconditional):
                next.branch = .immutable(offset, value != negated)
            case let (.immutable(offset, negated), .immutable(previous, known)) where offset == previous:
                return (value != negated) == known ? self : nil
            default:
                return nil
            }
            return next
        }
    }

    private func block(_ items: CodeBlockItemListSyntax, from route: Route) -> [Route] {
        var routes = [route]
        for item in items {
            routes = routes.flatMap { $0.exit == nil ? advance(item.item, from: $0) : [$0] }
        }
        return routes
    }

    private func advance(_ item: CodeBlockItemSyntax.Item, from route: Route) -> [Route] {
        let expression = item.as(ExpressionStmtSyntax.self)?.expression ?? item.as(ExprSyntax.self)
        if let branch = expression?.as(IfExprSyntax.self) {
            return branches(branch, from: route)
        }
        if let branch = expression?.as(SwitchExprSyntax.self) {
            return cases(branch, from: route)
        }
        if let guardStmt = item.as(GuardStmtSyntax.self) {
            guard let predicate = symbols.predicate(guardStmt.conditions, handler: handler) else { return [] }
            let success = route.taking(true, for: predicate).map { [$0] } ?? []
            let failure = route.taking(false, for: predicate).map { block(guardStmt.body.statements, from: $0) } ?? []
            return success + failure
        }
        if let returned = item.as(ReturnStmtSyntax.self) {
            var next = route
            if let value = returned.expression {
                guard let update = simple(value, from: route) else { return [] }
                next = update
            }
            next.exit = returned.returnKeyword
            return [next]
        }
        if let deferred = item.as(DeferStmtSyntax.self) {
            return registered(deferred, from: route)
        }
        if let expression, let next = simple(expression, from: route) {
            return [next]
        }
        if let variable = item.as(VariableDeclSyntax.self), !symbols.references(variable, handler: handler),
           !symbols.containsNever(variable) {
            return [route]
        }
        return []
    }

    private func registered(_ deferred: DeferStmtSyntax, from route: Route) -> [Route] {
        var next = route
        for entry in deferred.body.statements {
            guard let expr = entry.item.as(ExprSyntax.self), let update = simple(expr, from: next) else { return [] }
            next = update
        }
        return [next]
    }

    private func simple(_ expression: ExprSyntax, from route: Route) -> Route? {
        guard !expression.is(IfExprSyntax.self), !expression.is(SwitchExprSyntax.self),
              !symbols.containsNever(expression) else { return nil }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName,
           name.text == handler.text, symbols.selectsHandler(name, handler: handler) {
            guard !symbols.references(call.arguments, handler: handler), call.trailingClosure == nil else { return nil }
            var next = route
            if next.called, next.duplicate == nil {
                next.duplicate = name
            }
            next.called = true
            return next
        }
        return symbols.references(expression, handler: handler) ? nil : route
    }

    private func branches(_ stmt: IfExprSyntax, from route: Route) -> [Route] {
        guard let predicate = symbols.predicate(stmt.conditions, handler: handler) else { return [] }
        let taken = route.taking(true, for: predicate).map { block(stmt.body.statements, from: $0) } ?? []
        guard let other = route.taking(false, for: predicate) else { return taken }
        if let body = stmt.elseBody?.as(CodeBlockSyntax.self) {
            return taken + block(body.statements, from: other)
        }
        if let nested = stmt.elseBody?.as(IfExprSyntax.self) {
            return taken + branches(nested, from: other)
        }
        return taken + [other]
    }

    private func cases(_ stmt: SwitchExprSyntax, from route: Route) -> [Route] {
        guard !symbols.references(stmt.subject, handler: handler), !symbols.containsNever(stmt.subject),
              let type = symbols.types[stmt.subject] else { return [] }
        var paths = [Route]()
        var booleanCases = Set<Bool>()
        var enumCases = Set<String>()
        for item in stmt.cases {
            guard let clause = item.as(SwitchCaseSyntax.self) else { return [] }
            let items = clause.label.as(SwitchCaseLabelSyntax.self)?.caseItems
            if type == "Swift.Bool", let predicate = symbols.predicate(stmt.subject) {
                guard let values = booleanValues(items, seen: booleanCases) else { return [] }
                for value in values.subtracting(booleanCases) {
                    if let next = route.taking(value, for: predicate) {
                        paths += block(clause.statements, from: next)
                    }
                }
                booleanCases.formUnion(values)
            } else if type == "WebKit.WKNavigationType", symbols.isNavigationTypeInput(stmt.subject),
                      let next = route.taking(true, for: .unknown) {
                guard recordCases(items, seen: &enumCases) else { return [] }
                paths += block(clause.statements, from: next)
            } else {
                return []
            }
        }
        return paths
    }

    private func booleanValues(_ items: SwitchCaseItemListSyntax?, seen: Set<Bool>) -> Set<Bool>? {
        guard let items else { return Set([true, false]).subtracting(seen) }
        var values = Set<Bool>()
        for item in items {
            guard item.whereClause == nil, let expr = item.pattern.as(ExpressionPatternSyntax.self),
                  let literal = expr.expression.as(BooleanLiteralExprSyntax.self) else { return nil }
            values.insert(literal.literal.text == "true")
        }
        return values
    }

    private func recordCases(_ items: SwitchCaseItemListSyntax?, seen: inout Set<String>) -> Bool {
        guard let items else { return true }
        for item in items {
            guard item.whereClause == nil, let expr = item.pattern.as(ExpressionPatternSyntax.self),
                  let member = expr.expression.as(MemberAccessExprSyntax.self),
                  let key = symbols.navigationCase(member.declName.baseName), seen.insert(key).inserted
            else { return false }
        }
        return true
    }
}
