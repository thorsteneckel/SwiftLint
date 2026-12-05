import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ShuffledFirstRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "shuffled_first",
        name: "Random Element over Shuffled First",
        description: "Prefer randomElement() when taking one random element of an array",
        rationale: """
            Shuffling an entire array before reading its first element takes work proportional to the
            array's size and constructs a shuffled array. randomElement() selects one element directly
            and also returns nil for an empty array. This rule recognizes array literals, locally
            declared arrays and array parameters in the function body. It skips calls that supply
            a random number generator because changing the algorithm may change the generator's
            subsequent state. Calls to first(where:) and multi-element samples are separate operations.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "let item = [1, 2, 3].randomElement()",
            "let item = [1, 2, 3].shuffled(using: &generator).first",
            "let item = [1, 2, 3].shuffled().first(where: isEven)",
            "let sample = [1, 2, 3].shuffled().prefix(2)",
            "let item = stream.shuffled().first",
        ]),
        triggeringExamples: #examples([
            "let item = [1, 2, 3].↓shuffled().first",
            "let names = [\"A\", \"B\"]\nlet name = names.↓shuffled().first",
            "func pick(from items: [Int]) -> Int? { items.↓shuffled().first }",
        ])
    )
}

private extension ShuffledFirstRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: MemberAccessExprSyntax) {
            guard let name = shuffledArrayMethod(before: node) else { return }
            violations.append(name.positionAfterSkippingLeadingTrivia)
        }
    }
}

private func shuffledArrayMethod(before first: MemberAccessExprSyntax) -> TokenSyntax? {
    guard !first.hasError, first.declName.baseName.text == "first",
          first.parent?.as(FunctionCallExprSyntax.self)?.calledExpression.id != first.id,
          let call = first.base?.as(FunctionCallExprSyntax.self),
          call.arguments.isEmpty, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
          let method = call.calledExpression.as(MemberAccessExprSyntax.self),
          method.declName.baseName.text == "shuffled",
          let base = method.base, isKnownArray(base) else { return nil }
    return method.declName.baseName
}

private func isKnownArray(_ expression: ExprSyntax) -> Bool {
    if expression.is(ArrayExprSyntax.self) {
        return true
    }
    guard let name = expression.as(DeclReferenceExprSyntax.self)?.baseName.text else { return false }
    var ancestor: Syntax? = Syntax(expression)
    while let node = ancestor {
        if let item = node.as(CodeBlockItemSyntax.self), let siblings = node.parent?.as(CodeBlockItemListSyntax.self) {
            return hasArrayBinding(name, before: item, in: siblings)
        }
        ancestor = node.parent
    }
    return false
}

private func hasArrayBinding(_ name: String, before use: CodeBlockItemSyntax, in siblings: CodeBlockItemListSyntax)
    -> Bool {
    for prior in siblings.prefix(while: { $0.id != use.id }).reversed() {
        if prior.item.is(IfConfigDeclSyntax.self) {
            return false
        }
        if let statement = prior.item.as(GuardStmtSyntax.self), guardBinds(name, in: statement) {
            return false
        }
        if let declaration = prior.item.as(VariableDeclSyntax.self),
           let binding = declaration.bindings.first(where: { binding in
               binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name
           }) {
            if let type = binding.typeAnnotation?.type {
                return isArrayType(type)
            }
            return binding.initializer?.value.is(ArrayExprSyntax.self) == true && declaration.attributes.isEmpty
        }
    }
    let body = siblings.parent?.as(CodeBlockSyntax.self)
    let function = body?.parent?.as(FunctionDeclSyntax.self)
    let parameter = function?.signature.parameterClause.parameters.first {
        ($0.secondName ?? $0.firstName).text == name
    }
    return parameter.map { isArrayType($0.type) } == true
}

private func guardBinds(_ name: String, in statement: GuardStmtSyntax) -> Bool {
    statement.conditions.contains { element in
        let pattern = element.condition.as(OptionalBindingConditionSyntax.self)?.pattern
            ?? element.condition.as(MatchingPatternConditionSyntax.self)?.pattern
        return pattern?.tokens(viewMode: .sourceAccurate).contains { $0.tokenKind == .identifier(name) } == true
    }
}

private func isArrayType(_ type: TypeSyntax) -> Bool {
    if type.is(ArrayTypeSyntax.self) {
        return true
    }
    if let member = type.as(MemberTypeSyntax.self) {
        return member.baseType.trimmedDescription == "Swift" && member.name.text == "Array"
    }
    return type.as(IdentifierTypeSyntax.self)?.name.text == "Array"
}
