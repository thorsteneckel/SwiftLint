import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct UninitializedLocalVariableRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "uninitialized_local_variable",
        name: "Local Variable Without Initializer",
        description: "Review a local variable declared without an explicit initializer",
        rationale: """
            This optional project-style advisory reports a single, explicitly typed local `var` declaration
            without an initializer. It checks declarations in function, initializer, deinitializer, accessor,
            and closure bodies. Only a simple, unqualified type name is considered. Directly written optional,
            implicitly unwrapped optional, generic, tuple, collection, and function types are skipped.

            A local variable can intentionally be initialized later, including in exhaustive branches. This rule
            does not analyze control flow or definite initialization, resolve type aliases, or infer whether a
            simple type name refers to an optional. It excludes `let`, multiple bindings, properties, globals,
            bindings with accessors, modifiers, attributes, macro contexts, conditional-compilation groups, and
            malformed declarations. Choose this policy only where its advisory fits the project; no fix is offered.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func f() { var value: Int = 0; print(value) }",
            "func f() { let value: Int; switch choice { case true: value = 1; case false: value = 2 } }",
            "func f() { var value: Int? }",
            "func f() { var value: Optional<Int> }",
            "func f() { var a, b: Int }",
            "struct S { var value: Int }",
            "var value: Int",
            "func f() { var value: Int { 1 } }",
            "@MainActor func f() { var value: Int }",
            "func f() {\n#if DEBUG\nvar value: Int\n#endif\n}",
        ]),
        triggeringExamples: #examples([
            "func f() { var ↓value: Int; value = 1 }",
            "let work = { var ↓result: String; result = \"done\" }",
            "struct S { init() { var ↓count: Int; count = 1 } }",
        ])
    )
}

private extension UninitializedLocalVariableRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: VariableDeclSyntax) {
            guard !node.hasError, node.bindingSpecifier.tokenKind == .keyword(.var),
                  node.parent?.is(CodeBlockItemSyntax.self) == true,
                  node.attributes.isEmpty, node.modifiers.isEmpty,
                  node.bindings.count == 1, let binding = node.bindings.first,
                  binding.initializer == nil, binding.accessorBlock == nil,
                  let identifier = binding.pattern.as(IdentifierPatternSyntax.self),
                  identifier.identifier.presence == .present,
                  let type = binding.typeAnnotation?.type.as(IdentifierTypeSyntax.self),
                  type.name.presence == .present, type.name.text != "Optional",
                  type.genericArgumentClause == nil, isEligibleLocalContext(node) else { return }
            violations.append(identifier.identifier.positionAfterSkippingLeadingTrivia)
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
