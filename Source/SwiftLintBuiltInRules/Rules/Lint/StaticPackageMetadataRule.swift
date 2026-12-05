import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct StaticPackageMetadataRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "static_package_metadata",
        name: "Static Package Metadata",
        description: "Declare static products, dependencies, platforms and targets in the package initializer",
        rationale: """
            Readers can see a package's static graph in one place when its Package initializer contains its
            `products`, `dependencies`, `platforms`, and `targets`. For example, prefer
            `let package = Package(name: "Core", targets: [.target(name: "Core")])` over assigning those
            targets immediately after constructing the package.

            The rule checks consecutive top-level assignments of literal lists and PackageDescription factories.
            An intervening statement, a configuration condition, or an expression depending on another binding
            can justify building the graph in stages.
            """,
        kind: .idiomatic,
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
        guard let tree = file.foldedSyntaxTree else { return [] }
        let resolver = Resolver(path: path, arguments: compilerArguments)
        var initialized: Set<String>?
        var results = [StyleViolation]()
        for item in tree.statements {
            if let labels = resolver.packageArguments(in: item) {
                initialized = labels
                continue
            }
            guard initialized != nil, let property = resolver.staticAssignment(in: item),
                  initialized?.insert(property.text).inserted == true else {
                initialized = nil
                continue
            }
            let location = Location(file: file, position: property.positionAfterSkippingLeadingTrivia)
            results.append(StyleViolation(ruleDescription: Self.description,
                                          severity: configuration.severity, location: location))
        }
        return results
    }
}

private extension StaticPackageMetadataRule {
    struct Resolver {
        let path: URL
        let arguments: [String]

        func packageArguments(in item: CodeBlockItemSyntax) -> Set<String>? {
            guard let variable = item.item.as(VariableDeclSyntax.self), variable.bindingSpecifier.text == "let",
                  let binding = variable.bindings.onlyElement,
                  binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "package",
                  let call = binding.initializer?.value.as(FunctionCallExprSyntax.self),
                  let label = call.arguments.first(where: { $0.label?.text == "name" })?.label,
                  let symbol = resolved(label), symbol.count == 3,
                  symbol.starts(with: ["PackageDescription", "Package"]),
                  symbol[2].hasPrefix("init(") else { return nil }
            return Set(call.arguments.compactMap { $0.label?.text })
        }

        func staticAssignment(in item: CodeBlockItemSyntax) -> TokenSyntax? {
            guard let assignment = item.item.as(InfixOperatorExprSyntax.self),
                  assignment.operator.is(AssignmentExprSyntax.self),
                  let member = assignment.leftOperand.as(MemberAccessExprSyntax.self),
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "package",
                  assignment.rightOperand.is(ArrayExprSyntax.self) else { return nil }
            let property = member.declName.baseName
            guard ["products", "dependencies", "platforms", "targets"].contains(property.text),
                  resolved(property) == ["PackageDescription", "Package", property.text],
                  isStatic(assignment.rightOperand) else { return nil }
            return property
        }

        private func isStatic(_ expression: ExprSyntax) -> Bool {
            if let array = expression.as(ArrayExprSyntax.self) {
                return array.elements.allSatisfy { isStatic($0.expression) }
            }
            if let string = expression.as(StringLiteralExprSyntax.self) {
                return string.representedLiteralValue != nil
            }
            if expression.is(BooleanLiteralExprSyntax.self) || expression.is(IntegerLiteralExprSyntax.self) {
                return true
            }
            if let member = expression.as(MemberAccessExprSyntax.self), member.base == nil {
                return resolved(member.declName.baseName)?.first == "PackageDescription"
            }
            guard let call = expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  let method = call.calledExpression.as(MemberAccessExprSyntax.self), method.base == nil,
                  resolved(method.declName.baseName)?.first == "PackageDescription" else { return false }
            return call.arguments.allSatisfy { isStatic($0.expression) }
        }

        private func resolved(_ token: TokenSyntax) -> [String]? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)?.components
        }
    }
}
