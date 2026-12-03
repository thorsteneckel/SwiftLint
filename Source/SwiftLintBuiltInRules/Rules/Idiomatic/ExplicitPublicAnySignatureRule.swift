import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ExplicitPublicAnySignatureRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "explicit_public_any_signature",
        name: "Explicit Public Any Signature",
        description: "Review explicit Any types in explicitly public function and initializer signatures",
        rationale: """
            This optional API-style advisory examines functions and initializers written with the `public` modifier.
            It reports each parameter or function result whose entire written type is the unqualified `Any` token.
            It does not resolve effective visibility: an enclosing declaration may limit access. An explicit `Any`
            can be appropriate for interoperability, heterogeneous data or an intentionally general API.

            The check excludes `open`, implicitly public members, properties, subscripts, `Swift.Any`, aliases,
            optional or nested types, `AnyObject`, and `any P`. Attributed parameters, declarations with syntax errors
            or attributes, and attributed enclosing declarations and closure signatures are skipped, as are macro
            contexts. Conditional compilation branches are inspected as written; macros and types are not resolved.
            A narrower type is not necessarily source- or binary-compatible, so no correction is offered.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func accept(_ value: Any) {}",
            "open class C { open func accept(_ value: Any) {} }",
            "public func accept(_ value: Any?) {}",
            "public func accept(_ value: [Any]) {}",
            "public func accept(_ value: Swift.Any) {}",
            "public func accept(_ value: AnyObject) -> any P { value as! any P }",
            "public typealias Item = Any\npublic func accept(_ value: Item) {}",
            "public protocol P { func accept(_ value: Any) }",
            "@objc public func accept(_ value: Any) {}",
            "@Example struct C { public func accept(_ value: Any) {} }",
        ]),
        triggeringExamples: #examples([
            "public func accept(_ value: ↓Any) {}",
            "public func transform(_ value: ↓Any) -> ↓Any { value }",
            "public struct Box { public init(_ value: ↓Any) {} }",
            "internal struct Container { public func value() -> ↓Any { 0 } }",
            "public func accept(_ a: ↓Any, _ b: ↓Any) {}",
        ])
    )
}

private extension ExplicitPublicAnySignatureRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) {
            guard !node.hasError, isExplicitlyPublic(node.modifiers), node.attributes.isEmpty,
                  !hasExcludedAncestor(node) else { return }
            checkParameters(node.signature.parameterClause.parameters)
            if let result = node.signature.returnClause?.type {
                checkType(result)
            }
        }

        override func visitPost(_ node: InitializerDeclSyntax) {
            guard !node.hasError, isExplicitlyPublic(node.modifiers), node.attributes.isEmpty,
                  !hasExcludedAncestor(node) else { return }
            checkParameters(node.signature.parameterClause.parameters)
        }

        private func isExplicitlyPublic(_ modifiers: DeclModifierListSyntax) -> Bool {
            modifiers.contains { $0.name.tokenKind == .keyword(.public) && $0.detail == nil }
        }

        private func checkParameters(_ parameters: FunctionParameterListSyntax) {
            for parameter in parameters where parameter.attributes.isEmpty {
                checkType(parameter.type)
            }
        }

        private func checkType(_ type: TypeSyntax) {
            guard let identifier = type.as(IdentifierTypeSyntax.self), identifier.name.text == "Any",
                  identifier.name.presence == .present, identifier.genericArgumentClause == nil else { return }
            violations.append(identifier.name.positionAfterSkippingLeadingTrivia)
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) {
                    return true
                }
                if let declaration = current.asProtocol((any WithAttributesSyntax).self),
                   !declaration.attributes.isEmpty {
                    return true
                }
                if let closure = current.as(ClosureExprSyntax.self),
                   let signature = closure.signature, !signature.attributes.isEmpty {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
