import SwiftSyntax

/// A straight-line decoder prelude. Every binding before construction must participate in the verified data flow.
struct NetworkJSONPrelude {
    private var initializers = [Int: ExprSyntax]()

    init?(before call: FunctionCallExprSyntax) {
        guard let returned = call.parent?.as(ReturnStmtSyntax.self),
              let item = returned.parent?.as(CodeBlockItemSyntax.self),
              let body = item.parent?.parent?.as(CodeBlockSyntax.self),
              body.parent?.is(FunctionDeclSyntax.self) == true else { return nil }
        for previous in body.statements.prefix(while: { $0.id != item.id }) {
            if let declaration = previous.item.as(VariableDeclSyntax.self),
               declaration.bindingSpecifier.tokenKind == .keyword(.let), declaration.attributes.isEmpty {
                for binding in declaration.bindings {
                    guard let initializer = binding.initializer?.value, let name = Self.name(of: binding.pattern)
                    else { return nil }
                    initializers[name.positionAfterSkippingLeadingTrivia.utf8Offset] = initializer
                }
            } else if let statement = previous.item.as(GuardStmtSyntax.self) {
                for condition in statement.conditions {
                    guard let binding = condition.condition.as(OptionalBindingConditionSyntax.self),
                          binding.bindingSpecifier.tokenKind == .keyword(.let),
                          let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                          let initializer = binding.initializer?.value else { return nil }
                    initializers[name.positionAfterSkippingLeadingTrivia.utf8Offset] = initializer
                }
            } else {
                return nil
            }
        }
    }

    private static func name(of pattern: PatternSyntax) -> TokenSyntax? {
        if let identifier = pattern.as(IdentifierPatternSyntax.self) {
            return identifier.identifier
        }
        guard let tuple = pattern.as(TuplePatternSyntax.self), tuple.elements.count == 2,
              tuple.elements.last?.pattern.is(WildcardPatternSyntax.self) == true else { return nil }
        return tuple.elements.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier
    }

    /// The network source resolver already verified these expressions. Trace its URL and tuple input declarations
    /// so that unrelated validation calls or guards—even when written as bindings—exclude the candidate.
    func dependsOnlyOnCheckedInputs(
        data: ExprSyntax, used: Set<Int>, declarationOffset: (TokenSyntax) -> Int?
    ) -> Bool {
        guard used.isSubset(of: initializers.keys) else { return false }
        var reachable = used
        var pending = [data]
        while let expression = pending.popLast() {
            for token in expression.tokens(viewMode: .sourceAccurate) {
                guard case .identifier = token.tokenKind, let offset = declarationOffset(token),
                      let initializer = initializers[offset], reachable.insert(offset).inserted else { continue }
                pending.append(initializer)
            }
        }
        return reachable.count == initializers.count
    }
}
