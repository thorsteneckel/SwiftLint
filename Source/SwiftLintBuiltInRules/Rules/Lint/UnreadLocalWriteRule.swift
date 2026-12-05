import SwiftLintCore
import SwiftSyntax

struct UnreadLocalWriteRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "unread_local_write",
        name: "Unread Local Write",
        description: "This value is overwritten or the function exits on every analyzed path before a read",
        rationale: """
            A local variable can be read even though one of the values assigned to it never reaches a reader.
            Track a local scalar through if/else branches, guard statements, switches and function exits.
            Preserve any effects of evaluating the right-hand side. Captures, inout uses, shadowing, observed storage
            and uses whose evaluation could be deferred require additional analysis.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f(_ flag: Bool) -> Int { var x = 1; if flag { x = 2 }; return x }",
            "func f() -> Int { var x = 1; let saved = x; x = 2; return saved + x }",
            "func f() -> Int { var x = 1; defer { print(x) }; x = 2; return x }",
            "func f() -> Int { var x = 1; let read = { x }; x = 2; return read() }",
        ]),
        triggeringExamples: #examples([
            "func f() -> Int { var ↓x = 1; x = 2; return x }",
            "func f(_ a: Bool) -> Int { var ↓x = 1; if a { x = 2 } else { return 3 }; return x }",
            "func f(_ a: Bool) -> Int { var x = 1; if a { return x }; ↓x = 2; x = 3; return x }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.flows.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.flows.flatMap { flow -> [StyleViolation] in
            guard let type = types[flow.read], Self.scalarTypes.contains(type) else { return [] }
            return flow.writes.map {
                StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                               location: Location(file: file, position: $0.positionAfterSkippingLeadingTrivia))
            }
        }
    }

    private static let scalarTypes: Set<String> = [
        "Swift.Bool",
        "Swift.Int",
        "Swift.Int8",
        "Swift.Int16",
        "Swift.Int32",
        "Swift.Int64",
        "Swift.Int128",
        "Swift.UInt",
        "Swift.UInt8",
        "Swift.UInt16",
        "Swift.UInt32",
        "Swift.UInt64",
        "Swift.UInt128",
        "Swift.Float",
        "Swift.Double",
    ]

    private final class Visitor: SyntaxVisitor {
        var flows = [(read: DeclReferenceExprSyntax, writes: [TokenSyntax])]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            guard node.attributes.isEmpty, let body = node.body, !body.hasError,
                  !body.tokens(viewMode: .sourceAccurate).contains(where: {
                      [.atSign, .pound, .poundIf].contains($0.tokenKind)
                  }) else { return }
            // Protocol requirements and overrides can inherit a result builder that defers assignment expressions.
            if node.parent?.is(MemberBlockItemSyntax.self) == true,
               !body.statements.contains(where: { $0.item.is(ReturnStmtSyntax.self) }) {
                return
            }
            for index in body.statements.indices {
                let item = body.statements[index]
                guard let variable = item.item.as(VariableDeclSyntax.self), variable.bindingSpecifier.text == "var",
                      variable.modifiers.isEmpty, variable.attributes.isEmpty,
                      let binding = variable.bindings.onlyElement,
                      binding.accessorBlock == nil,
                      let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else { continue }
                var flow = LocalWriteFlow(name: name)
                let suffix = body.statements[body.statements.index(after: index)...]
                let dead = flow.analyze(suffix, deadAtEnd: true)
                if dead, binding.initializer != nil {
                    flow.writes.append(name)
                }
                if flow.writes.isNotEmpty,
                   let read = body.unambiguousRead(of: name, after: variable.endPositionBeforeTrailingTrivia) {
                    flows.append((read, flow.writes))
                }
            }
        }
    }
}

private struct LocalWriteFlow {
    let name: TokenSyntax
    var writes = [TokenSyntax]()

    mutating func analyze(_ items: some Collection<CodeBlockItemSyntax>, deadAtEnd: Bool) -> Bool {
        var dead = deadAtEnd
        for item in items.reversed() {
            if let assignment = item.item.as(InfixOperatorExprSyntax.self),
               let target = assignment.localAssignmentTarget, target.text == name.text {
                if dead {
                    writes.append(target)
                }
                dead = !assignment.rightOperand.mentions(name)
            } else if let branch = item.item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self) {
                dead = analyze(branch, deadAtEnd: dead)
            } else if let selection = item.item.as(ExpressionStmtSyntax.self)?.expression.as(SwitchExprSyntax.self) {
                dead = analyze(selection, deadAtEnd: dead)
            } else if let guardStmt = item.item.as(GuardStmtSyntax.self) {
                let onFailure = analyze(guardStmt.body.statements, deadAtEnd: false)
                dead = dead && onFailure && !guardStmt.conditions.mentions(name)
            } else if let exit = item.item.as(ReturnStmtSyntax.self) {
                dead = exit.expression?.mentions(name) != true
            } else if let exit = item.item.as(ThrowStmtSyntax.self) {
                dead = !exit.expression.mentions(name)
            } else if item.item.is(ExprSyntax.self) || item.item.is(VariableDeclSyntax.self) {
                dead = dead && !item.mentions(name)
            } else {
                // Other control flow may introduce a new successor or an exceptional edge.
                dead = false
            }
        }
        return dead
    }

    private mutating func analyze(_ selection: SwitchExprSyntax, deadAtEnd: Bool) -> Bool {
        var allDead = !selection.subject.mentions(name)
        var hasDefault = false
        for element in selection.cases {
            guard let branch = element.as(SwitchCaseSyntax.self) else { return false }
            let dead = analyze(branch.statements, deadAtEnd: deadAtEnd)
            allDead = allDead && dead && !branch.label.mentions(name)
            hasDefault = hasDefault || branch.label.is(SwitchDefaultLabelSyntax.self)
        }
        return allDead && hasDefault
    }

    private mutating func analyze(_ branch: IfExprSyntax, deadAtEnd: Bool) -> Bool {
        let thenDead = analyze(branch.body.statements, deadAtEnd: deadAtEnd)
        let elseDead: Bool
        switch branch.elseBody {
        case let .codeBlock(body): elseDead = analyze(body.statements, deadAtEnd: deadAtEnd)
        case let .ifExpr(next): elseDead = analyze(next, deadAtEnd: deadAtEnd)
        case nil: elseDead = deadAtEnd
        }
        return thenDead && elseDead && !branch.conditions.mentions(name)
    }
}

private extension CodeBlockSyntax {
    func unambiguousRead(of name: TokenSyntax, after declaration: AbsolutePosition) -> DeclReferenceExprSyntax? {
        var read: DeclReferenceExprSyntax?
        for token in tokens(viewMode: .sourceAccurate) where token.matches(name) && token.id != name.id {
            guard token.text == name.text, let reference = token.parent?.as(DeclReferenceExprSyntax.self),
                  reference.isUncaptured(in: self), let parent = reference.parent else { return nil }
            if let assignment = parent.as(InfixOperatorExprSyntax.self),
               assignment.operator.is(AssignmentExprSyntax.self) {
                if assignment.rightOperand.id == reference.id, token.position >= declaration {
                    read = reference
                }
            } else if parent.is(ReturnStmtSyntax.self) || parent.is(InitializerClauseSyntax.self) ||
                        parent.is(ConditionElementSyntax.self) || parent.is(SwitchExprSyntax.self) {
                if token.position >= declaration {
                    read = reference
                }
            } else {
                // In particular, a function or operator argument may be an escaping autoclosure.
                return nil
            }
        }
        return read
    }
}

private extension DeclReferenceExprSyntax {
    func isUncaptured(in body: CodeBlockSyntax) -> Bool {
        var node = parent
        while let current = node, current.id != body.id {
            switch current.kind {
            case .closureExpr, .functionDecl, .accessorBlock, .memberBlock, .deferStmt, .catchClause: return false
            case .variableDecl where current.as(VariableDeclSyntax.self)?.modifiers.isEmpty == false: return false
            default: node = current.parent
            }
        }
        return true
    }
}

private extension InfixOperatorExprSyntax {
    var localAssignmentTarget: TokenSyntax? {
        guard `operator`.is(AssignmentExprSyntax.self) else { return nil }
        return leftOperand.as(DeclReferenceExprSyntax.self)?.baseName
    }
}

private extension SyntaxProtocol {
    func mentions(_ name: TokenSyntax) -> Bool {
        tokens(viewMode: .sourceAccurate).contains { $0.matches(name) }
    }
}

private extension TokenSyntax {
    func matches(_ name: TokenSyntax) -> Bool {
        if text == name.text {
            return true
        }
        return (text.hasPrefix("`") || name.text.hasPrefix("`")) && Identifier(self) == Identifier(name)
    }
}
