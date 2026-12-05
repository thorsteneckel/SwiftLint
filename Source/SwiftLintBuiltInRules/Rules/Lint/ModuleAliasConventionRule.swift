import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ModuleAliasConventionRule: AnalyzerRule {
    var configuration = ModuleAliasConventionConfiguration()

    static let description = RuleDescription(
        identifier: "module_alias_convention",
        name: "Module Alias Convention",
        description: "Use a configured name for an existing SwiftPM module alias",
        rationale: """
            Configure `module_aliases` with one or more entries. Each entry names a `package` identity,
            its `product`, the original `module` and the `allowed_names` for that module. For example,
            a project may allow `SharedCore` and `VendorCore` for module `Core` of product `SDK`
            in package `vendor-sdk` to account for a name collision.

            The rule checks literal entries in `moduleAliases:` on SwiftPM product dependencies.
            Package and product matching is exact. Dependencies that do not declare an alias,
            computed values, and ordinary import declarations need no mapping.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let versioned = #/Package@swift-[0-9]+(?:\.[0-9]+){0,2}\.swift/#
        guard !configuration.moduleAliases.isEmpty, let path = file.path,
              path.lastPathComponent == "Package.swift" ||
                path.lastPathComponent.wholeMatch(of: versioned) != nil else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.calls.flatMap { call -> [StyleViolation] in
            let rules = configuration.moduleAliases.filter { $0.package == call.package && $0.product == call.product }
            guard !rules.isEmpty,
                  let symbol = ResolvedSymbolPath(at: call.label, in: path, compilerArguments: compilerArguments),
                  symbol.components == [
                    "PackageDescription",
                    "Target",
                    "Dependency",
                    "product(name:package:moduleAliases:condition:)",
                  ] else { return [] }
            return call.elements.compactMap { element -> StyleViolation? in
                guard let module = element.key.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                      let alias = element.value.as(StringLiteralExprSyntax.self)?.representedLiteralValue
                else { return nil }
                let allowed = Set(rules.filter { $0.module == module }.flatMap(\.allowedNames))
                guard !allowed.isEmpty, !allowed.contains(alias) else { return nil }
                let reason = "Use one of \(allowed.sorted().joined(separator: ", ")) for module `\(module)` " +
                    "in `\(call.package)` product `\(call.product)`"
                let location = Location(file: file, position: element.value.positionAfterSkippingLeadingTrivia)
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location, reason: reason)
            }
        }
    }

    private struct ProductAliases {
        let label: TokenSyntax
        let package: String
        let product: String
        let elements: DictionaryElementListSyntax
    }

    private final class Visitor: SyntaxVisitor {
        var calls = [ProductAliases]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let argument = node.arguments.first(where: { $0.label?.text == "moduleAliases" }),
                  let label = argument.label,
                  let dictionary = argument.expression.as(DictionaryExprSyntax.self),
                  let elements = dictionary.content.as(DictionaryElementListSyntax.self),
                  let package = literal("package", in: node), let product = literal("name", in: node)
            else { return }
            calls.append(ProductAliases(label: label, package: package, product: product, elements: elements))
        }

        private func literal(_ label: String, in call: FunctionCallExprSyntax) -> String? {
            call.arguments.first { $0.label?.text == label }?.expression.as(StringLiteralExprSyntax.self)?
                .representedLiteralValue
        }
    }
}
