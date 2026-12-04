import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct OverwrittenPackagePropertyRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "overwritten_package_property",
        name: "Overwritten Package Property",
        description: "Avoid consecutive assignments that overwrite a package manifest property before it is read",
        rationale: """
            In `Package.swift`, the second of two adjacent literal assignments to the same package property \
            determines its value. Review the earlier assignment for a missing condition or a mistaken property name.

            For example, `package.name = "Server"` followed by `package.name = "Client"` loses the first name.
            The rule follows a top-level constant initialized with `Package(...)` after importing PackageDescription.
            With additional imports, qualify the initializer as `PackageDescription.Package(...)`. Calls, aliases,
            conditional branches, compound assignments, and interpolated values require a separate review.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )
}

private extension OverwrittenPackagePropertyRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
            guard file.path?.lastPathComponent == "Package.swift", !node.hasError,
                  !node.statements.contains(where: shadowsPackageName) else { return .skipChildren }
            let imports = node.statements.compactMap { $0.item.as(ImportDeclSyntax.self) }
            let isManifest = imports.contains { declaration in
                declaration.importKindSpecifier == nil && declaration.path.trimmedDescription == "PackageDescription"
            }
            guard isManifest else { return .skipChildren }
            let allowUnqualified = imports.allSatisfy { $0.path.trimmedDescription == "PackageDescription" }
            var packages = Set<String>()
            var previous: MemberAccessExprSyntax?
            for item in node.statements {
                if let name = packageBinding(in: item, allowUnqualified: allowUnqualified) { packages.insert(name) }
                let current = propertyAssignment(in: item, packages: packages)
                if let previous, let current,
                   previous.base?.trimmedDescription == current.base?.trimmedDescription,
                   previous.declName.baseName.text == current.declName.baseName.text {
                    violations.append(previous.declName.baseName.positionAfterSkippingLeadingTrivia)
                }
                previous = current
            }
            return .skipChildren
        }

        private func shadowsPackageName(_ item: CodeBlockItemSyntax) -> Bool {
            let names = ["Package", "PackageDescription"]
            if let conditional = item.item.as(IfConfigDeclSyntax.self) {
                return conditional.tokens(viewMode: .sourceAccurate).contains { names.contains($0.text) }
            }
            if let declaration = item.item.as(DeclSyntax.self)?.asProtocol((any NamedDeclSyntax).self) {
                return names.contains(declaration.name.text.trimmingCharacters(in: CharacterSet(charactersIn: "`")))
            }
            return item.item.as(VariableDeclSyntax.self)?.bindings.contains { binding in
                binding.pattern.tokens(viewMode: .sourceAccurate).contains { token in
                    names.contains(token.text.trimmingCharacters(in: CharacterSet(charactersIn: "`")))
                }
            } == true
        }

        private func packageBinding(in item: CodeBlockItemSyntax, allowUnqualified: Bool) -> String? {
            guard let variable = item.item.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
                  variable.bindingSpecifier.tokenKind == .keyword(.let), variable.bindings.count == 1,
                  let binding = variable.bindings.first, let name = binding.pattern.as(IdentifierPatternSyntax.self),
                  let call = binding.initializer?.value.as(FunctionCallExprSyntax.self) else { return nil }
            if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
               member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "PackageDescription",
               member.declName.baseName.text == "Package" {
                return name.identifier.text
            }
            if allowUnqualified, call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "Package" {
                return name.identifier.text
            }
            return nil
        }

        private func propertyAssignment(
            in item: CodeBlockItemSyntax, packages: Set<String>
        ) -> MemberAccessExprSyntax? {
            guard let sequence = item.item.as(SequenceExprSyntax.self), sequence.elements.count == 3,
                  sequence.elements.dropFirst().first?.is(AssignmentExprSyntax.self) == true,
                  let member = sequence.elements.first?.as(MemberAccessExprSyntax.self),
                  let base = member.base?.as(DeclReferenceExprSyntax.self), packages.contains(base.baseName.text),
                  let value = sequence.elements.last else { return nil }
            switch member.declName.baseName.text {
            case "name", "pkgConfig":
                if let literal = value.as(StringLiteralExprSyntax.self), literal.segments.allSatisfy({
                    $0.is(StringSegmentSyntax.self)
                }) { return member }
                let clearsSetting = member.declName.baseName.text == "pkgConfig" && value.is(NilLiteralExprSyntax.self)
                return clearsSetting ? member : nil
            case "dependencies", "products", "targets", "platforms", "providers":
                return value.as(ArrayExprSyntax.self)?.elements.isEmpty == true ? member : nil
            default:
                return nil
            }
        }
    }
}
