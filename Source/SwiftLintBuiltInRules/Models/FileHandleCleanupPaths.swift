import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Tracks paths that still own one locally acquired Foundation file handle.
struct FileHandleCleanupPaths {
    let path: URL
    let arguments: [String]
    let constants: FileLocalConstants
    let types: SourceKitExpressionTypes
    let opening: FunctionCallExprSyntax
    let names: Set<String>

    private enum Flow {
        case open, handled, missed, unknown

        func joined(with other: Self) -> Self {
            if self == .missed || other == .missed {
                return .missed
            }
            if self == .unknown || other == .unknown {
                return .unknown
            }
            return self == .open || other == .open ? .open : .handled
        }
    }

    func leavesHandleOpen(_ items: [CodeBlockItemSyntax]) -> Bool {
        let result = scan(items)
        return result == .open || result == .missed
    }

    private func scan(_ items: some Sequence<CodeBlockItemSyntax>) -> Flow {
        for item in items {
            let flow = step(item)
            if flow != .open {
                return flow
            }
        }
        return .open
    }

    private func step(_ item: CodeBlockItemSyntax) -> Flow {
        if let flow = scopedBlock(item) {
            return flow
        }
        let expression = item.item.as(ExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression
        if let branch = expression?.as(IfExprSyntax.self) {
            return conditional(branch)
        }
        if let branch = item.item.as(GuardStmtSyntax.self) {
            return guarded(branch)
        }
        if let expression, types[expression] == "Swift.Never" {
            return .handled
        }
        if closes(item) {
            return .handled
        }
        if item.item.is(IfConfigDeclSyntax.self) || expression?.is(SwitchExprSyntax.self) == true ||
            item.item.is(WhileStmtSyntax.self) || item.item.is(RepeatStmtSyntax.self) ||
            item.item.is(ForStmtSyntax.self) {
            return .unknown
        }
        let use = facts(in: item)
        if use.escapes {
            return .unknown
        }
        if use.throwsOut || item.item.is(ReturnStmtSyntax.self) || item.item.is(ThrowStmtSyntax.self) ||
            item.item.is(BreakStmtSyntax.self) || item.item.is(ContinueStmtSyntax.self) {
            return .missed
        }
        return .open
    }

    private func scopedBlock(_ item: CodeBlockItemSyntax) -> Flow? {
        if let deferred = item.item.as(DeferStmtSyntax.self) {
            if cleanup(deferred.body) {
                return .handled
            }
            return facts(in: deferred.body).usesHandle ? .unknown : .open
        }
        if let block = item.item.as(DoStmtSyntax.self) {
            if cleanup(block.body) {
                return .handled
            }
            return block.catchClauses.isEmpty ? scan(block.body.statements) : .unknown
        }
        return nil
    }

    private func guarded(_ branch: GuardStmtSyntax) -> Flow {
        if let constant = literalCondition(branch.conditions) {
            return constant == .keyword(.true) ? .open : scan(branch.body.statements)
        }
        let condition = facts(in: branch.conditions)
        if condition.escapes {
            return .unknown
        }
        if condition.throwsOut {
            return .missed
        }
        return scan(branch.body.statements).joined(with: .open)
    }

    private func literalCondition(_ conditions: ConditionElementListSyntax) -> TokenKind? {
        conditions.onlyElement?.condition.as(BooleanLiteralExprSyntax.self)?.literal.tokenKind
    }

    private func conditional(_ branch: IfExprSyntax) -> Flow {
        let condition = facts(in: branch.conditions)
        if condition.escapes {
            return .unknown
        }
        if condition.throwsOut {
            return .missed
        }
        let constant = literalCondition(branch.conditions)
        if constant == .keyword(.true) {
            return scan(branch.body.statements)
        }
        let then = constant == .keyword(.false) ? Flow.handled : scan(branch.body.statements)
        if let alternate = branch.elseBody?.as(CodeBlockSyntax.self) {
            return then.joined(with: scan(alternate.statements))
        }
        if let alternate = branch.elseBody?.as(IfExprSyntax.self) {
            return then.joined(with: conditional(alternate))
        }
        return then.joined(with: .open)
    }

    private func cleanup(_ block: CodeBlockSyntax) -> Bool {
        guard let item = block.statements.onlyElement else { return false }
        if let nested = item.item.as(DoStmtSyntax.self) {
            return cleanup(nested.body)
        }
        return closes(item)
    }

    private func closes(_ item: CodeBlockItemSyntax) -> Bool {
        guard let expression = item.item.as(ExprSyntax.self) ?? item.item.as(ReturnStmtSyntax.self)?.expression
        else { return false }
        let actual = expression.as(TryExprSyntax.self)?.expression ?? expression
        guard let call = actual.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
              ["close", "closeFile"].contains(member.declName.baseName.text), owns(base),
              let symbol = foundationMember(member) else { return false }
        return ["close()", "closeFile()"].contains(symbol)
    }

    private func owns(_ input: ExprSyntax) -> Bool {
        let raw = input.as(OptionalChainingExprSyntax.self)?.expression ?? input
        let value = raw.as(ForceUnwrapExprSyntax.self)?.expression ?? raw
        guard let name = value.as(DeclReferenceExprSyntax.self)?.baseName, names.contains(name.text)
        else { return false }
        var seen = Set<Int>()
        guard let bound = constants.value(of: value, in: path, arguments: arguments, visited: &seen)
        else { return false }
        let initializer = bound.as(TryExprSyntax.self)?.expression ?? bound
        return initializer.id == opening.id
    }

    private func foundationMember(_ member: MemberAccessExprSyntax) -> String? {
        let symbol = ResolvedSymbolPath(at: member.declName.baseName, in: path, compilerArguments: arguments,
                                        requiringSystem: true)?.components
        guard let symbol, symbol.count == 3, symbol.prefix(2) == ["Foundation", "FileHandle"] else { return nil }
        return symbol[2]
    }

    private func facts(in node: some SyntaxProtocol) -> Uses {
        let finder = References(viewMode: .sourceAccurate)
        finder.walk(node)
        var uses = Uses()
        for reference in finder.names where owns(ExprSyntax(reference)) {
            uses.usesHandle = true
            guard !captured(reference, before: Syntax(node)), isLocalUse(reference) else {
                uses.escapes = true
                return uses
            }
        }
        uses.throwsOut = finder.attempts.contains { attempt in
            guard !captured(attempt, before: Syntax(node), includeRecovery: true),
                  let call = attempt.expression.as(FunctionCallExprSyntax.self),
                  let type = types[call.calledExpression] else { return false }
            let tree = Parser.parse(source: "typealias Callee = " + type)
            let alias = tree.statements.first?.item.as(TypeAliasDeclSyntax.self)
            let function = alias?.initializer.value.as(FunctionTypeSyntax.self)
            guard let error = function?.effectSpecifiers?.throwsClause else { return false }
            return !["Swift.Never", "Never"].contains(error.type?.trimmedDescription)
        }
        return uses
    }

    private func isLocalUse(_ reference: DeclReferenceExprSyntax) -> Bool {
        if let clause = reference.parent?.as(InitializerClauseSyntax.self),
           let binding = clause.parent?.as(PatternBindingSyntax.self),
           let declaration = binding.parent?.parent?.as(VariableDeclSyntax.self),
           declaration.bindingSpecifier.tokenKind == .keyword(.let), declaration.attributes.isEmpty,
           binding.pattern.is(IdentifierPatternSyntax.self) {
            return true
        }
        var base = Syntax(reference)
        if let wrapped = base.parent,
           wrapped.is(OptionalChainingExprSyntax.self) || wrapped.is(ForceUnwrapExprSyntax.self) {
            base = wrapped
        }
        guard let member = base.parent?.as(MemberAccessExprSyntax.self), member.base?.id == base.id,
              let call = member.parent?.as(FunctionCallExprSyntax.self), call.calledExpression.id == member.id,
              let symbol = foundationMember(member) else { return false }
        return Self.localMethods.contains(symbol)
    }

    private func captured(
        _ child: some SyntaxProtocol, before boundary: Syntax, includeRecovery: Bool = false
    ) -> Bool {
        var node = Syntax(child)
        while node.id != boundary.id, let parent = node.parent {
            if includeRecovery, parent.as(TryExprSyntax.self)?.questionOrExclamationMark != nil {
                return true
            }
            if parent.is(ClosureExprSyntax.self) || parent.is(FunctionDeclSyntax.self) {
                return true
            }
            node = parent
        }
        return false
    }

    private static let localMethods: Set<String> = [
        "read(upToCount:)",
        "readToEnd()",
        "readData(ofLength:)",
        "readDataToEndOfFile()",
        "write(contentsOf:)",
        "write(_:)",
        "synchronize()",
        "synchronizeFile()",
        "offset()",
        "seek(toOffset:)",
        "seekToEnd()",
        "truncate(atOffset:)",
    ]

    private struct Uses {
        var usesHandle = false
        var escapes = false
        var throwsOut = false
    }

    private final class References: SyntaxVisitor {
        var names = [DeclReferenceExprSyntax]()
        var attempts = [TryExprSyntax]()

        override func visitPost(_ node: DeclReferenceExprSyntax) { names.append(node) }

        override func visitPost(_ node: TryExprSyntax) {
            if node.questionOrExclamationMark == nil {
                attempts.append(node)
            }
        }
    }
}
