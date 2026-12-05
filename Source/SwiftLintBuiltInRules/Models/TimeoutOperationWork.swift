import SwiftSyntax

/// Work that a cancellation-based timeout cannot interrupt on the current path.
struct TimeoutOperationWork {
    let symbols: TimeoutOperationSymbols

    func findings(in closure: ClosureExprSyntax) -> [TokenSyntax] {
        var findings = [TokenSyntax]()
        for item in closure.statements {
            let code = item.item
            if let (token, body) = unboundedLoop(code) {
                if cannotCancel(body, unbounded: true) {
                    findings.append(token)
                }
                break
            }
            if let loop = code.as(ForStmtSyntax.self) {
                guard let size = symbols.rangeSize(loop) else { break }
                if size == .long, cannotCancel(loop.body, unbounded: false) {
                    findings.append(loop.forKeyword)
                }
                guard hasOnlyIntegerWork(loop.body) else { break }
                continue
            }
            let variable = code.as(VariableDeclSyntax.self)
            let returned = code.as(ReturnStmtSyntax.self)
            let expression = code.as(ExprSyntax.self) ?? returned?.expression ??
                variable?.bindings.onlyElement?.initializer?.value
            guard let expression else { break }
            let base = expression.as(TryExprSyntax.self)?.expression ?? expression
            if let call = base.as(FunctionCallExprSyntax.self), let name = symbols.configuredWork(call) {
                findings.append(name)
            }
            if returned != nil || symbols.types[base] == "Swift.Never" ||
                base.is(IfExprSyntax.self) || base.is(SwitchExprSyntax.self) {
                break
            }
        }
        return findings
    }

    private func unboundedLoop(_ item: CodeBlockItemSyntax.Item) -> (TokenSyntax, CodeBlockSyntax)? {
        if let loop = item.as(WhileStmtSyntax.self), let condition = loop.conditions.onlyElement?.condition,
           condition.as(ExprSyntax.self)?.as(BooleanLiteralExprSyntax.self)?.literal.text == "true" {
            return (loop.whileKeyword, loop.body)
        }
        if let loop = item.as(RepeatStmtSyntax.self),
           loop.condition.as(BooleanLiteralExprSyntax.self)?.literal.text == "true" {
            return (loop.repeatKeyword, loop.body)
        }
        return nil
    }

    private func hasOnlyIntegerWork(_ body: CodeBlockSyntax) -> Bool {
        body.statements.allSatisfy { item in
            guard let operation = item.item.as(InfixOperatorExprSyntax.self) else { return false }
            return symbols.hasIntegerWork(operation)
        }
    }

    private func cannotCancel(_ body: CodeBlockSyntax, unbounded: Bool) -> Bool {
        let visitor = OperationExitVisitor(symbols: symbols, unbounded: unbounded)
        visitor.walk(body)
        guard !visitor.mayExit else { return false }
        if unbounded {
            return true
        }
        return body.statements.contains { item in
            guard let value = item.item.as(ExprSyntax.self) else { return false }
            if let operation = value.as(InfixOperatorExprSyntax.self) {
                return symbols.hasIntegerWork(operation)
            }
            return value.as(FunctionCallExprSyntax.self).flatMap(symbols.configuredWork) != nil
        }
    }
}

private final class OperationExitVisitor: SyntaxVisitor {
    let symbols: TimeoutOperationSymbols
    let unbounded: Bool
    var mayExit = false

    init(symbols: TimeoutOperationSymbols, unbounded: Bool) {
        self.symbols = symbols
        self.unbounded = unbounded
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    override func visit(_: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    override func visitPost(_: IfConfigDeclSyntax) { mayExit = true }

    override func visitPost(_: ReturnStmtSyntax) { mayExit = true }

    override func visitPost(_: ThrowStmtSyntax) { mayExit = true }

    override func visitPost(_: BreakStmtSyntax) { mayExit = true }

    override func visitPost(_: ContinueStmtSyntax) {
        if !unbounded {
            mayExit = true
        }
    }

    override func visitPost(_ node: TryExprSyntax) {
        if node.questionOrExclamationMark?.tokenKind != .postfixQuestionMark {
            mayExit = true
        }
    }

    override func visitPost(_ node: AwaitExprSyntax) {
        guard let call = node.expression.as(FunctionCallExprSyntax.self), let name = symbols.taskOperation(call),
              name == "yield()" || name.hasPrefix("sleep(") else {
            mayExit = true
            return
        }
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        if symbols.types[node] == "Swift.Never" {
            mayExit = true
        } else if !unbounded, symbols.taskOperation(node) == nil, symbols.configuredWork(node) == nil {
            mayExit = true
        }
    }
}
