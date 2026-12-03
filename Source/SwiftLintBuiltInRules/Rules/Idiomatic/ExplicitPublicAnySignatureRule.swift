import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ExplicitPublicAnySignatureRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "explicit_public_any_signature",
        name: "Explicit Public Any Signature",
        description: "Review explicit Any types in public and open function and initializer signatures",
        rationale: """
            This optional API-style advisory examines functions written with `public` or `open` and initializers
            written with `public`. It reports each parameter or function result whose entire written type is the
            unqualified `Any` token. It does not resolve effective visibility: an enclosing declaration may limit
            access. `Any` can be appropriate for interoperability, heterogeneous data or intentionally general APIs;
            a finding asks for review and does not prove that an equivalent narrower type exists.

            Explicit Objective-C attributes, `@objc` extensions and `@objcMembers` classes are exempt, unless the
            member is explicitly `@nonobjc`. Other Objective-C exposure is not inferred. The check excludes implicitly
            public members (including protocol requirements and members of public extensions), properties, subscripts,
            `Swift.Any`, aliases, optional or nested types, `AnyObject`, and `any P`. Declarations with syntax errors,
            attribute arguments and macro contexts are skipped. Conditional compilation branches are inspected as
            written; macros and types are not resolved. A narrower type may not be source- or binary-compatible, so
            no correction is offered.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func accept(_ value: Any) {}",
            "@objcMembers class C { public func accept(_ value: Any) {} }",
            "public func accept(_ value: Any?) {}",
            "public func accept(_ value: [Any]) {}",
            "public func accept(_ value: Swift.Any) {}",
            "public func accept(_ value: AnyObject) -> any P { value as! any P }",
            "public typealias Item = Any\npublic func accept(_ value: Item) {}",
            "public protocol P { func accept(_ value: Any) }",
            "@objc public func accept(_ value: Any) {}",
            "@objc extension C { public func accept(_ value: Any) {} }",
        ]),
        triggeringExamples: #examples([
            "public func accept(_ value: ↓Any) {}",
            "@MainActor public func accept(_ value: ↓Any) {}",
            "open class C { open func accept(_ value: ↓Any) {} }",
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
            guard !node.hasError, isExplicitlyPublic(node.modifiers, allowOpen: true),
                  !isObjectiveC(node, attributes: node.attributes), !hasExcludedAncestor(node) else { return }
            checkParameters(node.signature.parameterClause.parameters)
            if let result = node.signature.returnClause?.type {
                checkType(result)
            }
        }

        override func visitPost(_ node: InitializerDeclSyntax) {
            guard !node.hasError, isExplicitlyPublic(node.modifiers, allowOpen: false),
                  !isObjectiveC(node, attributes: node.attributes), !hasExcludedAncestor(node) else { return }
            checkParameters(node.signature.parameterClause.parameters)
        }

        private func isExplicitlyPublic(_ modifiers: DeclModifierListSyntax, allowOpen: Bool) -> Bool {
            modifiers.contains {
                $0.detail == nil && ($0.name.tokenKind == .keyword(.public) ||
                    (allowOpen && $0.name.tokenKind == .keyword(.open)))
            }
        }

        private func isObjectiveC(_ node: some SyntaxProtocol, attributes: AttributeListSyntax) -> Bool {
            let objcAttributes = [
                "objc",
                "IBAction",
                "IBOutlet",
                "IBInspectable",
                "GKInspectable",
                "IBDesignable",
                "NSManaged",
            ]
            if objcAttributes.contains(where: { attributes.contains(attributeNamed: $0) }) {
                return true
            }
            guard !attributes.contains(attributeNamed: "nonobjc") else { return false }
            var ancestor = node.parent
            while let current = ancestor {
                if let classDecl = current.as(ClassDeclSyntax.self) {
                    return classDecl.attributes.contains(attributeNamed: "objcMembers")
                }
                if let extensionDecl = current.as(ExtensionDeclSyntax.self) {
                    return extensionDecl.attributes.contains(attributeNamed: "objc")
                }
                if current.asProtocol((any DeclGroupSyntax).self) != nil {
                    return false
                }
                ancestor = current.parent
            }
            return false
        }

        private func checkParameters(_ parameters: FunctionParameterListSyntax) {
            for parameter in parameters {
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
                ancestor = current.parent
            }
            return false
        }
    }
}
