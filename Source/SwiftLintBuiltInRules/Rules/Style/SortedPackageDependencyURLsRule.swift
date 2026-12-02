import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct SortedPackageDependencyURLsRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "sorted_package_dependency_urls",
        name: "Sorted Package Dependency URLs",
        description: "Review the order of simple package dependency URLs in a manifest",
        rationale: """
            A project may choose to list package dependencies by their written URL, for example:

            ```swift
            Package(dependencies: [
                .package(url: "https://example.com/a", from: "1.0.0"),
                .package(url: "https://example.com/b", from: "1.0.0"),
            ])
            ```

            This optional advisory checks
            `Package.swift` files with a direct `import PackageDescription` and a written `Package(...)` call whose
            `dependencies` argument is an array of at least two `.package` calls with a `url` and a `from`,
            `exact`, `branch`, or `revision` argument. A literal `name` argument is also supported with `from`,
            `branch`, or `revision`. All these values must be plain, unescaped, nonempty visible ASCII string
            literals. Adjacent URL spellings are compared byte by byte, case-sensitively; equal spellings are accepted.

            A whole list is skipped if it contains comments, blank physical lines, other dependency forms, dynamic
            expressions, raw strings, macro or attribute contexts, or syntax errors. This narrow policy avoids
            crossing visible groups. It does not derive package identities or resolve symbols: the file name,
            import, and written call are not proof that the standard PackageDescription APIs are being invoked.
            URL validity, package graph behavior, and whether reordering is safe are not established. The rule
            offers no automatic correction.
            """,
        kind: .style,
        requiresFileOnDisk: true
    )
}

private extension SortedPackageDependencyURLsRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
            guard file.path?.lastPathComponent == "Package.swift", !node.hasError,
                  node.statements.contains(where: isPackageDescriptionImport) else { return .skipChildren }
            return .visitChildren
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, !hasExcludedAncestor(node), isPackageCall(node),
                  let array = dependencyArray(node), array.elements.count >= 2,
                  !hasComments(array), !hasBlankLine(array) else { return }

            var items: [(bytes: [UInt8], position: AbsolutePosition)] = []
            for element in array.elements {
                guard let item = packageURL(element.expression) else { return }
                items.append(item)
            }
            for (previous, current) in zip(items, items.dropFirst()) {
                if current.bytes.lexicographicallyPrecedes(previous.bytes) {
                    violations.append(current.position)
                }
            }
        }

        private func isPackageDescriptionImport(_ item: CodeBlockItemSyntax) -> Bool {
            guard let declaration = item.item.as(ImportDeclSyntax.self), !declaration.hasError,
                  declaration.importKindSpecifier == nil, declaration.path.count == 1,
                  let name = declaration.path.first?.name, name.presence == .present else { return false }
            return name.text == "PackageDescription"
        }

        private func isPackageCall(_ call: FunctionCallExprSyntax) -> Bool {
            guard let reference = call.calledExpression.as(DeclReferenceExprSyntax.self),
                  reference.baseName.text == "Package", reference.argumentNames == nil,
                  call.leftParen?.presence == .present, call.rightParen?.presence == .present,
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return false }
            return true
        }

        private func dependencyArray(_ call: FunctionCallExprSyntax) -> ArrayExprSyntax? {
            var argument: LabeledExprSyntax?
            for item in call.arguments where item.label?.text == "dependencies" {
                guard argument == nil else { return nil }
                argument = item
            }
            return argument?.expression.as(ArrayExprSyntax.self)
        }

        private func packageURL(_ expression: ExprSyntax) -> (bytes: [UInt8], position: AbsolutePosition)? {
            guard let call = expression.as(FunctionCallExprSyntax.self), !call.hasError,
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.base == nil,
                  member.declName.baseName.text == "package", member.declName.argumentNames == nil,
                  call.leftParen?.presence == .present, call.rightParen?.presence == .present,
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
            let arguments = Array(call.arguments)
            guard (2...3).contains(arguments.count) else { return nil }
            let hasName = arguments.count == 3
            if hasName {
                guard arguments[0].label?.text == "name", asciiLiteral(arguments[0].expression) != nil else {
                    return nil
                }
            }
            let urlArgument = arguments[hasName ? 1 : 0]
            let requirement = arguments[hasName ? 2 : 1]
            guard urlArgument.label?.text == "url", let label = requirement.label?.text,
                  ["from", "exact", "branch", "revision"].contains(label),
                  !(hasName && label == "exact"), let url = asciiLiteral(urlArgument.expression),
                  asciiLiteral(requirement.expression) != nil else { return nil }
            return (url, urlArgument.expression.positionAfterSkippingLeadingTrivia)
        }

        private func asciiLiteral(_ expression: ExprSyntax) -> [UInt8]? {
            guard let literal = expression.as(StringLiteralExprSyntax.self), !literal.hasError,
                  literal.openingPounds == nil, literal.closingPounds == nil,
                  literal.openingQuote.tokenKind == .stringQuote, literal.closingQuote.tokenKind == .stringQuote,
                  literal.segments.count == 1, let segment = literal.segments.first?.as(StringSegmentSyntax.self)
            else { return nil }
            let bytes = Array(segment.content.text.utf8)
            guard !bytes.isEmpty, bytes.allSatisfy({ (33...126).contains($0) && $0 != 92 }) else { return nil }
            return bytes
        }

        private func hasComments(_ array: ArrayExprSyntax) -> Bool {
            for token in array.tokens(viewMode: .sourceAccurate) {
                if token.positionAfterSkippingLeadingTrivia != array.leftSquare.positionAfterSkippingLeadingTrivia,
                   token.leadingTrivia.containsComments {
                    return true
                }
                if token.positionAfterSkippingLeadingTrivia != array.rightSquare.positionAfterSkippingLeadingTrivia,
                   token.trailingTrivia.containsComments {
                    return true
                }
            }
            return false
        }

        private func hasBlankLine(_ array: ArrayExprSyntax) -> Bool {
            let source = array.trimmedDescription.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            return source.split(separator: "\n", omittingEmptySubsequences: false)
                .dropFirst().dropLast().contains { $0.allSatisfy(\.isWhitespace) }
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
