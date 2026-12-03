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
            suppress the check. Effect and capture behavior cannot always be inferred from written syntax; even a
            closure without a capture list may capture local state or be used as a value.

            This is a review hint, not proof that a named local function is appropriate or equivalent. Type inference,
            overloads, recursion, escaping, evaluation order, and captures can change behavior. No conversion or
            automatic correction is provided. `closure_body_length` concerns length, and `immediately_invoked_closure`
            reviews a different form.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let transform = { (x: Int) -> Int in x + 1 }",
            "func f() { var transform = { (x: Int) -> Int in x + 1 } }",
            "func f() { let transform: (Int) -> Int = { (x: Int) -> Int in x + 1 } }",
            "func f() { let transform = { [value] (x: Int) -> Int in x + value } }",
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
                  signature.effectSpecifiers == nil, signature.yieldClause == nil, signature.returnClause != nil,
                  signature.inKeyword.presence == .present, !closure.statements.isEmpty,
                  let clause = signature.parameterClause?.as(ClosureParameterClauseSyntax.self),
                  clause.leftParen.presence == .present, clause.rightParen.presence == .present,
                  !clause.parameters.isEmpty, clause.parameters.allSatisfy(isTypedParameter),
                  !containsExcludedSyntax(Syntax(node)), isEligibleLocalContext(node) else { return }
            violations.append(pattern.identifier.positionAfterSkippingLeadingTrivia)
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

        private func isEligibleLocalContext(_ node: VariableDeclSyntax) -> Bool {
            var ancestor = node.parent
            var insideCallable = false
            while let current = ancestor {
                if current.is(IfConfigDeclSyntax.self) || current.is(MacroExpansionExprSyntax.self) ||
                    current.is(MacroExpansionDeclSyntax.self) || current.is(AttributeSyntax.self) {
                    return false
                }
                if let declaration = current.asProtocol((any WithAttributesSyntax).self),
                   !declaration.attributes.isEmpty {
                    return false
                }
                if let closure = current.as(ClosureExprSyntax.self),
                   let signature = closure.signature, !signature.attributes.isEmpty {
                    return false
                }
                if current.is(FunctionDeclSyntax.self) || current.is(InitializerDeclSyntax.self) ||
                    current.is(DeinitializerDeclSyntax.self) || current.is(AccessorBlockSyntax.self) ||
                    current.is(ClosureExprSyntax.self) {
                    insideCallable = true
                } else if !insideCallable, current.asProtocol((any DeclGroupSyntax).self) != nil {
                    return false
                }
                ancestor = current.parent
            }
            return insideCallable
        }
    }
}
