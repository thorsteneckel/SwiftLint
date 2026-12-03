import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct RestrictedLocalVariableNamesRule: Rule {
    var configuration = RestrictedLocalVariableNamesConfiguration()

    private static let exampleConfiguration = ["restricted_names": ["foo", "l"]]

    static let description = RuleDescription(
        identifier: "restricted_local_variable_names",
        name: "Restricted Local Variable Names",
        description: "Review configured names in simple local variable declarations",
        rationale: """
            This optional project policy checks the single identifier of a simple local `let` or `var` declaration
            in a function, initializer, deinitializer, accessor, or closure body. The `restricted_names` list is
            empty by default, so no name is restricted until configured. Each configured name must match the entire
            identifier, case-sensitively and as an exact Unicode scalar sequence; no Unicode normalization or
            confusable-character detection is performed. Enclosing source backticks are removed before matching;
            configured names must be written without backticks. The discard `_` is never reported.

            Multiple bindings, tuple patterns, properties, globals, parameters, `if let` and `for` bindings,
            attributed or modified declarations, attributed enclosing declarations and closures, macro contexts,
            and malformed declarations are excluded. Conditional-compilation branches are inspected as written;
            generated sources are not identified automatically and may need project file exclusions. The rule does
            not resolve symbols, types, or references and offers no automatic rename. `identifier_name` checks other
            naming constraints, while `inclusive_language` checks case-folded substrings and may also report a name.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func f() { let foo = 1 }",
            "func f() { let Foo = 1 }".asExample(configuration: Self.exampleConfiguration),
            "func f() { let foobar = 1 }".asExample(configuration: Self.exampleConfiguration),
            "let foo = 1".asExample(configuration: Self.exampleConfiguration),
            "struct S { let foo = 1 }".asExample(configuration: Self.exampleConfiguration),
            "func f(foo: Int) {}".asExample(configuration: Self.exampleConfiguration),
            "func f() { let foo = 1, other = 2 }".asExample(configuration: Self.exampleConfiguration),
            "@MainActor func f() { let foo = 1 }".asExample(configuration: Self.exampleConfiguration),
        ]),
        triggeringExamples: #examples([
            "func f() { let ↓foo = 1 }".asExample(configuration: Self.exampleConfiguration),
            "func f() { var ↓l = 1 }".asExample(configuration: Self.exampleConfiguration),
            "func f() { let ↓`foo` = 1 }".asExample(configuration: Self.exampleConfiguration),
            "let work = { let ↓foo = 1 }".asExample(configuration: Self.exampleConfiguration),
        ])
    )
}

private extension RestrictedLocalVariableNamesRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: VariableDeclSyntax) {
            guard !configuration.restrictedNames.isEmpty, !node.hasError,
                  node.parent?.is(CodeBlockItemSyntax.self) == true,
                  node.attributes.isEmpty, node.modifiers.isEmpty,
                  node.bindings.count == 1, let binding = node.bindings.first,
                  binding.accessorBlock == nil,
                  let identifier = binding.pattern.as(IdentifierPatternSyntax.self),
                  identifier.identifier.presence == .present, isEligibleLocalContext(node) else { return }
            let token = identifier.identifier
            let text = token.text
            let name = text.hasPrefix("`") && text.hasSuffix("`") ? String(text.dropFirst().dropLast()) : text
            guard name != "_", configuration.restrictedNames.contains(where: {
                $0.unicodeScalars.elementsEqual(name.unicodeScalars)
            }) else { return }
            violations.append(token.positionAfterSkippingLeadingTrivia)
        }

        private func isEligibleLocalContext(_ node: VariableDeclSyntax) -> Bool {
            var ancestor = node.parent
            var insideCallable = false
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) {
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
