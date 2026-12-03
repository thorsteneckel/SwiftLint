import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct UnqualifiedPrintCallRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "unqualified_print_call",
        name: "Unqualified Print Call",
        description: "Review a direct unqualified print call in a callable body",
        rationale: """
            This optional project advisory reports a statement written as an unqualified `print` call with one
            unlabeled argument inside a function, initializer, deinitializer, accessor, or closure. It inspects
            conditional-compilation branches as written. Top-level script calls, member or module-qualified calls,
            calls with no argument, multiple or labeled arguments, trailing commas or closures, malformed calls,
            calls inside macros, and attributed enclosing contexts are outside this narrow check. Macro expressions
            used as arguments are not expanded.

            This is a spelling-based review hint. A local or imported declaration can shadow `print`, so the rule
            does not establish which function is called, its output destination, or whether the output is intended.
            Command-line programs and other tools can intentionally print as part of their product behavior. The
            appropriate logging or output policy depends on the target and project. The rule does not resolve
            symbols, recommend a particular replacement, or provide an automatic correction.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "print(\"script output\")",
            "func f() { Swift.print(\"output\") }",
            "func f() { logger.print(\"output\") }",
            "func f() { print() }",
            "func f() { print(first, second) }",
            "func f() { print(message, terminator: \"\") }",
            "func f() { debugPrint(message) }",
            "@MainActor func f() { print(message) }",
            "func f() { #example({ print(message) }) }",
            "func f() { let text = \"print(message)\" }",
            "func f() { print(message".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "func f() { ↓print(message) }",
            "func main() { ↓print(\"CLI output can be intentional\") }",
            "let action = { ↓print(value) }",
            "func f() { func print(_ value: String) {}; ↓print(\"shadowed\") }",
        ])
    )
}

private extension UnqualifiedPrintCallRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, node.parent?.is(CodeBlockItemSyntax.self) == true,
                  node.leftParen?.presence == .present, node.rightParen?.presence == .present,
                  node.trailingClosure == nil, node.additionalTrailingClosures.isEmpty,
                  let reference = node.calledExpression.as(DeclReferenceExprSyntax.self),
                  reference.baseName.presence == .present, reference.baseName.text == "print",
                  case .identifier = reference.baseName.tokenKind, reference.argumentNames == nil,
                  let argument = node.arguments.onlyElement, argument.label == nil,
                  argument.trailingComma == nil, isEligibleCallableContext(node) else { return }
            violations.append(reference.positionAfterSkippingLeadingTrivia)
        }

        private func isEligibleCallableContext(_ node: some SyntaxProtocol) -> Bool {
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
