import Foundation
import SwiftLintCore
import SwiftSyntax

struct ToolchainPackageGraphRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "toolchain_package_graph",
        name: "Toolchain Package Graph",
        description: "Document package graph additions that depend on the compiler version",
        rationale: """
            A package's swift-tools-version header sets its minimum supported toolchain. A later
            `#if compiler(>=...)` may add a product, target, or dependency that callers on older supported
            toolchains cannot see. Put a short explanation immediately above the directive or on its line.
            Compare `swift package dump-package` with the supported toolchains in CI.

            The rule checks active, single-branch compiler guards at the top level of the manifest. It resolves
            additions to PackageDescription arrays. Platform conditions, differences in API spelling and version
            checks already satisfied by the declared tools version can remain undocumented.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let versioned = #/Package@swift-[0-9]+(?:\.[0-9]+){0,2}\.swift/#
        guard let path = file.path, path.lastPathComponent == "Package.swift" ||
                path.lastPathComponent.wholeMatch(of: versioned) != nil else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let index = compilerArguments.lastIndex(of: "-package-description-version"),
              let tools = compilerArguments.dropFirst(index + 1).first,
              let tree = file.foldedSyntaxTree else { return [] }
        let resolver = Resolver(path: path, arguments: compilerArguments)
        let threshold = #/compiler\s*\(\s*>=\s*([0-9]+(?:\.[0-9]+){0,2})\s*\)/#
        return tree.statements.compactMap { item in
            guard let conditional = item.item.as(IfConfigDeclSyntax.self), let clause = conditional.clauses.onlyElement,
                  let condition = clause.condition,
                  let version = condition.trimmedDescription.wholeMatch(of: threshold),
                  SwiftVersion(rawValue: tools) < SwiftVersion(rawValue: String(version.1)),
                  !hasExplanation(before: clause.poundKeyword, after: condition),
                  let statements = clause.elements?.as(CodeBlockItemListSyntax.self),
                  statements.contains(where: resolver.addsToGraph) else { return nil }
            let location = Location(file: file, position: clause.poundKeyword.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }

    private func hasExplanation(before keyword: TokenSyntax, after condition: ExprSyntax) -> Bool {
        let trivia = keyword.leadingTrivia.description
        let lines = trivia.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let previous = lines.dropLast().last?.trimmingCharacters(in: .whitespaces) ?? ""
        let trailing = condition.trailingTrivia.description.trimmingCharacters(in: .whitespaces)
        return [previous, trailing].contains { line in
            guard line.hasPrefix("//") || line.hasPrefix("/*") else { return false }
            let body = line.trimmingCharacters(in: CharacterSet(charactersIn: "/ *\t")).lowercased()
            return body.contains(where: \.isLetter) && !["swiftlint:", "swiftformat:", "swift-tools-version:", "mark:"]
                .contains(where: body.hasPrefix)
        }
    }
}

private extension ToolchainPackageGraphRule {
    struct Resolver {
        let path: URL
        let arguments: [String]

        func addsToGraph(_ statement: CodeBlockItemSyntax) -> Bool {
            if let binary = statement.item.as(InfixOperatorExprSyntax.self),
               let operation = binary.operator.as(BinaryOperatorExprSyntax.self)?.operator,
               operation.text == "+=", let array = binary.rightOperand.as(ArrayExprSyntax.self),
               !array.elements.isEmpty,
               graphMember(binary.leftOperand), resolved(operation) == ["Swift", "Array", "+=(_:_:)"] {
                return true
            }
            guard let call = statement.item.as(FunctionCallExprSyntax.self), let item = call.arguments.onlyElement,
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "append", let base = member.base,
                  graphMember(base) else { return false }
            let method = resolved(member.declName.baseName)
            if item.label == nil {
                return method == ["Swift", "Array", "append(_:)"]
            }
            return item.label?.text == "contentsOf" && method == ["Swift", "Array", "append(contentsOf:)"] &&
                item.expression.as(ArrayExprSyntax.self)?.elements.isEmpty == false
        }

        private func graphMember(_ expression: ExprSyntax) -> Bool {
            guard let member = expression.as(MemberAccessExprSyntax.self),
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "package" else { return false }
            let property = member.declName.baseName
            return ["products", "targets", "dependencies"].contains(property.text) &&
                resolved(property) == ["PackageDescription", "Package", property.text]
        }

        private func resolved(_ token: TokenSyntax) -> [String]? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)?.components
        }
    }
}
