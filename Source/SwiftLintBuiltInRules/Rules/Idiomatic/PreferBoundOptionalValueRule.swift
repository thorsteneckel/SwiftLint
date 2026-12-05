import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

struct PreferBoundOptionalValueRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_bound_optional_value",
        name: "Prefer Bound Optional Value",
        description: "Use the already-bound value for this call on an immutable optional",
        rationale: """
            A successful optional binding provides a stable unwrapped value. A subsequent discarded method call
            can use that binding directly. The analyzer follows immutable local variables and parameters through
            a guard or a standalone if whose result is discarded. It stops at suspension points and checks that each
            name still refers to its original declaration.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ s: String?) { if let v = s { print(v); v.forEach { _ in } } }",
            "func f(_ s: String?) { if let v = s { print(v); let n = s?.lowercased(); print(n as Any) } }",
            "func f(_ s: inout String?) { if let v = s { print(v); s = nil; s?.forEach { _ in } } }",
            "func f(_ s: String?) { if let v = s { print(v) } else { s?.forEach { _ in } } }",
            "struct Box { var text: String?; func f() { if let v = text { print(v); text?.forEach { _ in } } } }",
            "func f(_ s: String?) async { if let v = s { print(v); await Task.yield(); s?.forEach { _ in } } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ s: String?) { if let v = s { print(v); s↓?.forEach { _ in } } }",
            "func f(_ s: String?) { guard let v = s else { return }; print(v); s↓?.forEach { _ in } }",
            "func f(_ s: String?) { if let v = s { print(v); s↓?.forEach { _ in } } else { print(0) } }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let candidates = Visitor(viewMode: .sourceAccurate).walk(tree: file.syntaxTree, handler: \.candidates)
        guard !candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return candidates.sorted { $0.key < $1.key }.compactMap { position, binding in
            guard types[binding.original]?.hasPrefix("Swift.Optional<") == true else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position),
                                  reason: "Use the already-bound '\(binding.name)' for this call")
        }
    }

    private struct Binding {
        let name: String
        let original: DeclReferenceExprSyntax
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [AbsolutePosition: Binding]()

        override func visitPost(_ node: OptionalBindingConditionSyntax) {
            guard node.bindingSpecifier.tokenKind == .keyword(.let), node.typeAnnotation == nil,
                  let alias = node.pattern.as(IdentifierPatternSyntax.self),
                  let original = node.initializer?.value.as(DeclReferenceExprSyntax.self),
                  let declaration = original.declaration(named: original.baseName), declaration.isStableLocalValue,
                  let statements = node.successfulStatements else { return }

            for statement in statements {
                if statement.endsStraightLineExecution {
                    break
                }
                guard let call = statement.item.as(FunctionCallExprSyntax.self),
                      let chain = call.calledExpression.as(MemberAccessExprSyntax.self)?.base?
                        .as(OptionalChainingExprSyntax.self),
                      let receiver = chain.expression.as(DeclReferenceExprSyntax.self),
                      receiver.baseName.text == original.baseName.text,
                      receiver.declaration(named: receiver.baseName)?.id == declaration.id,
                      receiver.declaration(named: alias.identifier)?.id == alias.id else { continue }
                candidates[chain.questionMark.positionAfterSkippingLeadingTrivia] = Binding(
                    name: alias.identifier.text, original: original
                )
            }
        }
    }
}

private extension OptionalBindingConditionSyntax {
    var successfulStatements: CodeBlockItemListSyntax.SubSequence? {
        guard let condition = parent?.as(ConditionElementSyntax.self),
              let conditions = condition.parent?.as(ConditionElementListSyntax.self),
              let index = conditions.index(of: condition) else { return nil }
        let followingConditions = conditions[conditions.index(after: index)...]
        guard !followingConditions.contains(where: {
            $0.tokens(viewMode: .sourceAccurate).contains { $0.tokenKind == .keyword(.await) }
        }) else { return nil }
        if let branch = conditions.parent?.as(IfExprSyntax.self), branch.isDiscardedConditional {
            return branch.body.statements[...]
        }
        guard let guardStatement = conditions.parent?.as(GuardStmtSyntax.self),
              let item = guardStatement.parent?.as(CodeBlockItemSyntax.self),
              let statements = item.parent?.as(CodeBlockItemListSyntax.self),
              let itemIndex = statements.index(of: item) else { return nil }
        return statements[statements.index(after: itemIndex)...]
    }
}

private extension IfExprSyntax {
    var isDiscardedConditional: Bool {
        if elseBody == nil {
            return true
        }
        guard let item = parent?.as(ExpressionStmtSyntax.self)?.parent?.as(CodeBlockItemSyntax.self),
              let items = item.parent?.as(CodeBlockItemListSyntax.self), let index = items.index(of: item)
        else { return false }
        if items.index(after: index) != items.endIndex {
            return true
        }
        guard let function = items.parent?.as(CodeBlockSyntax.self)?.parent?.as(FunctionDeclSyntax.self)
        else { return false }
        return function.signature.returnClause == nil
    }
}

private extension CodeBlockItemSyntax {
    var endsStraightLineExecution: Bool {
        switch Syntax(item).kind {
        case .returnStmt, .throwStmt, .continueStmt, .breakStmt, .fallThroughStmt: return true
        default: return tokens(viewMode: .sourceAccurate).contains { $0.tokenKind == .keyword(.await) }
        }
    }
}

private extension DeclReferenceExprSyntax {
    func declaration(named token: TokenSyntax) -> Syntax? {
        guard let identifier = Identifier(token) else { return nil }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names): return names.first.map { Syntax($0.syntax) }
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }
}

private extension Syntax {
    var isStableLocalValue: Bool {
        if let parameter = `as`(FunctionParameterSyntax.self) {
            return parameter.attributes.isEmpty && !parameter.type.is(AttributedTypeSyntax.self)
        }
        guard let pattern = `as`(IdentifierPatternSyntax.self),
              let binding = pattern.parent?.as(PatternBindingSyntax.self), binding.accessorBlock == nil,
              let variable = binding.parent?.parent?.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
              variable.bindingSpecifier.tokenKind == .keyword(.let) else { return false }
        return variable.parent?.is(CodeBlockItemSyntax.self) == true
    }
}
