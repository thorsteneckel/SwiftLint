import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct AsciiDeclarationIdentifiersRule: Rule {
    var configuration = AsciiDeclarationIdentifiersConfiguration()

    static let description = RuleDescription(
        identifier: "ascii_declaration_identifiers",
        name: "ASCII Declaration Identifiers",
        description: "Review non-ASCII declaration and import identifiers",
        rationale: """
            Swift allows Unicode identifiers; a project may nevertheless adopt an ASCII naming convention.
            This optional advisory checks written identifiers in type, function, macro, generic parameter,
            enum case, variable and parameter declarations, as well as import path components. Both external
            and local parameter names are checked. Set `check_imports` to false to skip import paths, and use
            `allowed_identifiers` for established API, domain, or interoperability names. Exceptions match the
            written UTF-8 bytes exactly, so canonically equivalent Unicode spellings remain distinct.

            Operator symbols, identifier references, comments, strings, synthesized declarations, and code
            inside macro or attributed declaration contexts are not checked. Import attributes such as
            `@testable` do not by themselves exclude an import. The rule does not resolve APIs or references
            and provides no automatic rename. Existing `identifier_name` and `type_name` rules check different
            naming properties; swift-format's `IdentifiersMustBeASCII` can overlap with this policy.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "import Foundation",
            "struct Example { let name = \"Grüße\" }",
            "let `plain` = 1",
            "let größe = 1".asExample(configuration: ["allowed_identifiers": ["größe"]]),
            "import 日本語".asExample(configuration: ["check_imports": false]),
            "let x = größe",
            "// größe",
            "@Example struct Größe {}",
            "let x = #example(größe)",
        ]),
        triggeringExamples: #examples([
            "import ↓日本語",
            "@testable import ↓日本語",
            "struct ↓Größe { let ↓höhe: Int }",
            "func ↓grüße(_ name: Int) {}",
            "func greet(_ ↓名前: Int) {}",
            "enum Phase { case ↓stufeÉ }",
            "let ↓`größe` = 1",
            "let emoji = \"😀\"; let ↓größe = 1".asExample(testWrappingInString: false),
        ])
    )
}

private extension AsciiDeclarationIdentifiersRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ActorDeclSyntax) { check(node.name) }

        override func visitPost(_ node: ClassDeclSyntax) { check(node.name) }

        override func visitPost(_ node: StructDeclSyntax) { check(node.name) }

        override func visitPost(_ node: EnumDeclSyntax) { check(node.name) }

        override func visitPost(_ node: ProtocolDeclSyntax) { check(node.name) }

        override func visitPost(_ node: TypeAliasDeclSyntax) { check(node.name) }

        override func visitPost(_ node: AssociatedTypeDeclSyntax) { check(node.name) }

        override func visitPost(_ node: GenericParameterSyntax) { check(node.name) }

        override func visitPost(_ node: MacroDeclSyntax) { check(node.name) }

        override func visitPost(_ node: PrecedenceGroupDeclSyntax) { check(node.name) }

        override func visitPost(_ node: EnumCaseElementSyntax) { check(node.name) }

        override func visitPost(_ node: IdentifierPatternSyntax) { check(node.identifier) }

        override func visitPost(_ node: ClosureShorthandParameterSyntax) { check(node.name) }

        override func visitPost(_ node: AccessorParametersSyntax) { check(node.name) }

        override func visitPost(_ node: FunctionDeclSyntax) { check(node.name) }

        override func visitPost(_ node: FunctionParameterSyntax) {
            check(node.firstName)
            if let second = node.secondName {
                check(second)
            }
        }

        override func visitPost(_ node: ClosureParameterSyntax) {
            check(node.firstName)
            if let second = node.secondName {
                check(second)
            }
        }

        override func visitPost(_ node: EnumCaseParameterSyntax) {
            if let first = node.firstName {
                check(first)
            }
            if let second = node.secondName {
                check(second)
            }
        }

        override func visitPost(_ node: ImportDeclSyntax) {
            guard configuration.checkImports else { return }
            for component in node.path {
                check(component.name)
            }
        }

        private func check(_ token: TokenSyntax) {
            guard token.presence == .present, case .identifier = token.tokenKind,
                  !isInsideExcludedContext(token) else { return }
            let raw = token.text
            let name = raw.hasPrefix("`") && raw.hasSuffix("`") ? String(raw.dropFirst().dropLast()) : raw
            guard !configuration.allowedIdentifiers.contains(where: { $0.utf8.elementsEqual(name.utf8) }),
                  name.utf8.contains(where: { $0 >= 128 }) else {
                return
            }
            violations.append(token.positionAfterSkippingLeadingTrivia)
        }

        private func isInsideExcludedContext(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) {
                    return true
                }
                if !current.is(ImportDeclSyntax.self),
                   let declaration = current.asProtocol((any WithAttributesSyntax).self),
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
