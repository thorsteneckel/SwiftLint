import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct IdentityModuleAliasRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "identity_module_alias",
        name: "Identity Module Alias",
        description: "Review identical module alias names in explicit package dependency calls",
        rationale: """
            A package may contain an alias entry that maps a written module name to the same spelling, for example:

            ```swift
            Target.Dependency.product(name: "Foo", package: "foo", moduleAliases: ["Foo": "Foo"])
            ```

            This optional advisory checks only files named `Package.swift` with a direct `import PackageDescription`
            and a literal `moduleAliases` dictionary. It checks `Target.Dependency.product`, as well as `.product`
            directly in a literal `dependencies` array of a target-like call, or a variable explicitly typed as
            `Target.Dependency`, `[Target.Dependency]`, or `Array<Target.Dependency>` (including `Swift.Array`).
            It reports entries whose key and value are identical plain, unescaped ASCII identifier string literals.
            Other manifest names, dynamic mappings, interpolation, raw strings, macro or attribute contexts, and
            files containing syntax errors are outside this narrow check.

            A filename, import, and written call do not establish which symbol is resolved in executable manifest
            code. The rule does not resolve modules, evaluate the package graph, or claim that removing an entry
            preserves behavior. It offers no automatic correction.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )
}

private extension IdentityModuleAliasRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
            guard file.path?.lastPathComponent == "Package.swift", !node.hasError,
                  node.statements.contains(where: isPackageDescriptionImport) else { return .skipChildren }
            return .visitChildren
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, !isInsideMacroOrAttribute(node), isProductCall(node),
                  node.leftParen?.presence == .present, node.rightParen?.presence == .present,
                  node.trailingClosure == nil, node.additionalTrailingClosures.isEmpty else { return }
            var aliasArgument: LabeledExprSyntax?
            for argument in node.arguments where argument.label?.text == "moduleAliases" {
                guard aliasArgument == nil else { return }
                aliasArgument = argument
            }
            guard let argument = aliasArgument,
                  let dictionary = argument.expression.as(DictionaryExprSyntax.self),
                  let entries = dictionary.content.as(DictionaryElementListSyntax.self) else { return }

            for entry in entries {
                guard let key = simpleModuleName(entry.key), let value = simpleModuleName(entry.value),
                      key == value else { continue }
                violations.append(entry.key.positionAfterSkippingLeadingTrivia)
            }
        }

        private func isPackageDescriptionImport(_ item: CodeBlockItemSyntax) -> Bool {
            guard let declaration = item.item.as(ImportDeclSyntax.self), !declaration.hasError,
                  declaration.importKindSpecifier == nil, declaration.path.count == 1,
                  let name = declaration.path.first?.name, name.presence == .present else { return false }
            return name.text == "PackageDescription"
        }

        private func isProductCall(_ call: FunctionCallExprSyntax) -> Bool {
            guard let product = call.calledExpression.as(MemberAccessExprSyntax.self),
                  product.declName.argumentNames == nil, product.declName.baseName.text == "product" else {
                return false
            }
            guard let base = product.base else { return hasDirectTargetContext(call) }
            guard let dependency = base.as(MemberAccessExprSyntax.self),
                  dependency.declName.argumentNames == nil, dependency.declName.baseName.text == "Dependency",
                  let target = dependency.base?.as(DeclReferenceExprSyntax.self),
                  target.argumentNames == nil, target.baseName.text == "Target" else { return false }
            return true
        }

        private func hasDirectTargetContext(_ call: FunctionCallExprSyntax) -> Bool {
            if let binding = call.parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self),
               let type = binding.typeAnnotation?.type, isTargetDependencyType(type) {
                return true
            }
            guard let element = call.parent?.as(ArrayElementSyntax.self),
                  let array = element.parent?.parent?.as(ArrayExprSyntax.self) else { return false }
            if let binding = array.parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self),
               let type = binding.typeAnnotation?.type, isTargetDependencyArray(type) {
                return true
            }
            guard let argument = array.parent?.as(LabeledExprSyntax.self), argument.label?.text == "dependencies",
                  let targetCall = argument.parent?.parent?.as(FunctionCallExprSyntax.self),
                  let target = targetCall.calledExpression.as(MemberAccessExprSyntax.self),
                  target.declName.argumentNames == nil, ["target", "executableTarget", "testTarget", "plugin", "macro"]
                    .contains(target.declName.baseName.text)
            else { return false }
            guard let base = target.base else { return true }
            guard let reference = base.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil else {
                return false
            }
            return reference.baseName.text == "Target"
        }

        private func isTargetDependencyType(_ type: TypeSyntax) -> Bool {
            guard let annotation = type.as(MemberTypeSyntax.self), annotation.name.text == "Dependency",
                  annotation.genericArgumentClause == nil,
                  let base = annotation.baseType.as(IdentifierTypeSyntax.self), base.name.text == "Target",
                  base.genericArgumentClause == nil else { return false }
            return true
        }

        private func isTargetDependencyArray(_ type: TypeSyntax) -> Bool {
            if let array = type.as(ArrayTypeSyntax.self) {
                return isTargetDependencyType(array.element)
            }
            let arguments: GenericArgumentClauseSyntax?
            if let array = type.as(IdentifierTypeSyntax.self), array.name.text == "Array" {
                arguments = array.genericArgumentClause
            } else if let array = type.as(MemberTypeSyntax.self), array.name.text == "Array",
                      let base = array.baseType.as(IdentifierTypeSyntax.self), base.name.text == "Swift",
                      base.genericArgumentClause == nil {
                arguments = array.genericArgumentClause
            } else {
                return false
            }
            guard let arguments, arguments.arguments.count == 1,
                  let element = arguments.arguments.first?.argument.as(TypeSyntax.self) else { return false }
            return isTargetDependencyType(element)
        }

        private func simpleModuleName(_ expression: ExprSyntax) -> [UInt8]? {
            guard let literal = expression.as(StringLiteralExprSyntax.self), !literal.hasError,
                  literal.openingPounds == nil, literal.closingPounds == nil,
                  literal.openingQuote.tokenKind == .stringQuote, literal.closingQuote.tokenKind == .stringQuote,
                  literal.openingQuote.presence == .present, literal.closingQuote.presence == .present,
                  literal.segments.count == 1, let segment = literal.segments.first?.as(StringSegmentSyntax.self),
                  segment.content.presence == .present else { return nil }
            let bytes = Array(segment.content.text.utf8)
            guard let first = bytes.first, isIdentifierStart(first),
                  bytes.dropFirst().allSatisfy({ isIdentifierStart($0) || (48...57).contains($0) }) else { return nil }
            return bytes
        }

        private func isIdentifierStart(_ byte: UInt8) -> Bool {
            (65...90).contains(byte) || (97...122).contains(byte) || byte == 95
        }

        private func isInsideMacroOrAttribute(_ node: some SyntaxProtocol) -> Bool {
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
