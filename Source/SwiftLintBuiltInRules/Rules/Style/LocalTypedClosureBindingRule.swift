import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct LocalTypedClosureBindingRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "local_typed_closure_binding",
        name: "Local Typed Closure Binding",
        description: "Review a local binding to an explicitly typed closure",
        rationale: """
            This optional project-style advisory reports a simple local `let` bound directly to a closure with
            one or more explicitly typed parameters in parentheses and an explicit result type. The declaration
            must be inside a function, initializer, deinitializer, accessor, or another closure. Properties, global
            bindings, `var`, multiple or destructured bindings, explicit types on the binding, and immediately
            invoked closures are excluded.

            Closures with capture lists, attributes, written effect specifiers, empty parameter lists, untyped
            parameters, parameter attributes or declaration modifiers, variadic parameters, macros, conditional
            compilation, source-location directives, or syntax errors are skipped, as are attributed or macro and
            conditional-compilation enclosing contexts. A separate directive elsewhere in an enclosing body does not
            suppress the check.

            The closure's unqualified value references must resolve to declarations inside its own scope.
            The rule skips implicit captures, unresolved names and shorthand optional bindings. A binding can
            be called directly in its enclosing callable. Using it as a callback, returning it, storing it or
            referencing it from another callable suppresses the advisory.

            Review whether the closure represents a standalone algorithm before introducing a local function.
            The rule provides no automatic correction. `closure_body_length` concerns closure length, and
            `immediately_invoked_closure` reviews closures invoked at their declaration.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let transform = { (x: Int) -> Int in x + 1 }",
            "func f() { var transform = { (x: Int) -> Int in x + 1 } }",
            "func f() { let transform: (Int) -> Int = { (x: Int) -> Int in x + 1 } }",
            "func f() { let transform = { [value] (x: Int) -> Int in x + value } }",
            "func f(_ offset: Int) { let transform = { (x: Int) -> Int in x + offset } }",
            "func f() { let transform = { (x: Int) -> Int in x + 1 }; [1].map(transform) }",
            "func f() { let transform = { (x: Int) in x + 1 } }",
            "func f() { let value = { (x: Int) -> Int in x + 1 }(1) }",
            "@MainActor func f() { let transform = { (x: Int) -> Int in x + 1 } }",
        ]),
        triggeringExamples: #examples([
            "func f() { let ↓transform = { (x: Int) -> Int in x + 1 } }",
            "func f() { let ↓combine = { (x: Int, y: Int) -> Int in x + y } }",
            "let outer = { let ↓transform = { (x: Int) -> Int in x + 1 } }",
        ])
    )
}

private extension LocalTypedClosureBindingRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private var bindings = [Identifier: [AbsolutePosition: SyntaxIdentifier]]()

        override func visitPost(_ node: SourceFileSyntax) {
            guard !bindings.isEmpty else { return }
            for token in node.tokens(viewMode: .sourceAccurate) {
                guard let name = Identifier(token), bindings[name] != nil,
                      token.isUnqualifiedValue, let declaration = token.lexicalPosition(of: name),
                      let scope = bindings[name]?[declaration] else { continue }
                if token.parent?.parent?.as(FunctionCallExprSyntax.self)?.calledExpression.id != token.parent?.id ||
                    token.enclosingCallable != scope {
                    bindings[name]?.removeValue(forKey: declaration)
                }
            }
            for position in bindings.values.flatMap(\.keys).sorted() {
                violations.append(position)
            }
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            guard !node.hasError, node.bindingSpecifier.tokenKind == .keyword(.let),
                  node.parent?.is(CodeBlockItemSyntax.self) == true,
                  node.attributes.isEmpty, node.modifiers.isEmpty,
                  let binding = node.bindings.onlyElement, binding.typeAnnotation == nil,
                  binding.accessorBlock == nil,
                  let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
                  pattern.identifier.presence == .present, pattern.identifier.text != "_",
                  let closure = binding.initializer?.value.as(ClosureExprSyntax.self),
                  let signature = closure.signature, signature.attributes.isEmpty, signature.capture == nil,
                  let result = signature.returnClause,
                  signature.inKeyword.presence == .present, !closure.statements.isEmpty,
                  let clause = signature.parameterClause?.as(ClosureParameterClauseSyntax.self),
                  clause.leftParen.presence == .present, clause.rightParen.presence == .present,
                  clause.rightParen.nextToken(viewMode: .sourceAccurate)?.id == result.arrow.id,
                  !clause.parameters.isEmpty, clause.parameters.allSatisfy(isTypedParameter),
                  !containsExcludedSyntax(Syntax(node)), let scope = eligibleLocalScope(node),
                  let name = Identifier(pattern.identifier),
                  closure.usesOnlyItsOwnValues else { return }
            bindings[name, default: [:]][pattern.identifier.positionAfterSkippingLeadingTrivia] = scope
        }

        private func isTypedParameter(_ parameter: ClosureParameterSyntax) -> Bool {
            parameter.attributes.isEmpty && parameter.modifiers.isEmpty && parameter.firstName.presence == .present &&
                parameter.colon?.presence == .present && parameter.type != nil && parameter.ellipsis == nil
        }

        private func containsExcludedSyntax(_ node: Syntax) -> Bool {
            if node.is(IfConfigDeclSyntax.self) || node.is(PoundSourceLocationSyntax.self) ||
                node.is(MacroExpansionExprSyntax.self) || node.is(MacroExpansionDeclSyntax.self) ||
                node.is(AttributeSyntax.self) {
                return true
            }
            return node.children(viewMode: .sourceAccurate).contains { containsExcludedSyntax($0) }
        }

        private func eligibleLocalScope(_ node: VariableDeclSyntax) -> SyntaxIdentifier? {
            var ancestor = node.parent
            var scope: SyntaxIdentifier?
            while let current = ancestor {
                if current.is(IfConfigDeclSyntax.self) || current.is(MacroExpansionExprSyntax.self) ||
                    current.is(MacroExpansionDeclSyntax.self) || current.is(AttributeSyntax.self) {
                    return nil
                }
                if let declaration = current.asProtocol((any WithAttributesSyntax).self),
                   !declaration.attributes.isEmpty {
                    return nil
                }
                if let closure = current.as(ClosureExprSyntax.self),
                   let signature = closure.signature, !signature.attributes.isEmpty {
                    return nil
                }
                if scope == nil, current.isCallable {
                    scope = current.id
                } else if scope == nil, current.asProtocol((any DeclGroupSyntax).self) != nil {
                    return nil
                }
                ancestor = current.parent
            }
            return scope
        }
    }
}

private extension SyntaxProtocol {
    var enclosingCallable: SyntaxIdentifier? {
        var ancestor = parent
        while let node = ancestor {
            if node.isCallable {
                return node.id
            }
            ancestor = node.parent
        }
        return nil
    }
}

private extension Syntax {
    var isCallable: Bool {
        `is`(FunctionDeclSyntax.self) || `is`(ClosureExprSyntax.self) || `is`(InitializerDeclSyntax.self) ||
            `is`(DeinitializerDeclSyntax.self) || `is`(AccessorDeclSyntax.self) || `is`(AccessorBlockSyntax.self)
    }
}

private extension TokenSyntax {
    var isUnqualifiedValue: Bool {
        if let reference = parent?.as(DeclReferenceExprSyntax.self) {
            let member = reference.parent?.as(MemberAccessExprSyntax.self)?.declName
            return reference.baseName.id == id && member?.id != reference.id
        }
        if let capture = parent?.as(ClosureCaptureSyntax.self) {
            return capture.initializer == nil && capture.name.id == id
        }
        return false
    }

    func lexicalPosition(of name: Identifier) -> AbsolutePosition? {
        for result in lookup(name) {
            switch result {
            case let .fromScope(_, names): return names.first?.position
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }
}

private extension ClosureExprSyntax {
    var usesOnlyItsOwnValues: Bool {
        let local = positionAfterSkippingLeadingTrivia..<endPositionBeforeTrailingTrivia
        return !statements.tokens(viewMode: .sourceAccurate).contains { token in
            if token.parent?.is(SuperExprSyntax.self) == true {
                return true
            }
            if let binding = token.parent?.as(OptionalBindingConditionSyntax.self), binding.initializer == nil {
                return true
            }
            guard token.isUnqualifiedValue else { return false }
            guard let name = Identifier(token), let declaration = token.lexicalPosition(of: name)
            else { return true }
            return !local.contains(declaration)
        }
    }
}
