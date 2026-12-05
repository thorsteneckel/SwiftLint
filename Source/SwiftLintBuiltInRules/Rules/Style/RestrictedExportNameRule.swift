import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct RestrictedExportNameRule: RestrictedSymbolRule {
    var configuration = RestrictedExportNameConfiguration()

    private static let exampleConfig = ["names": ["main.InternalService": "Conflicts with the client module"]]

    static let description = RuleDescription(
        identifier: "restricted_export_name",
        name: "Restricted Export Name",
        description: "Review this new public name against the project's documented API restriction",
        rationale: """
            Configure `names` as a mapping from `Module.spelling` to the reason consumers cannot use
            that name. Provide the public symbol USRs from the last release in `released_symbols` to
            grandfather existing API. For example, read the identifiers from a release's public symbol
            graph. Coordinate an availability-based migration separately when changing a shipped name.

            The analyzer checks declarations and the visibility of their enclosing types, including
            extensions. Package-only names, SPI, overrides and protocol witnesses are exempt.
            """,
        kind: .style,
        nonTriggeringExamples: ["struct InternalService {}".asExample(configuration: exampleConfig)],
        triggeringExamples: ["public struct ↓InternalService {}".asExample(configuration: exampleConfig)],
        requiresFileOnDisk: true
    )

    static func acceptsSymbolPath(componentCount: Int) -> Bool { componentCount == 2 }

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let names = configuration.names.alternatives
        guard names.isNotEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let spellings = Set(names.keys.compactMap { $0.split(separator: ".").last.map(String.init) })
        var symbols = [AbsolutePosition: ResolvedSymbolPath]()
        func resolve(_ token: TokenSyntax) -> ResolvedSymbolPath? {
            let position = token.positionAfterSkippingLeadingTrivia
            if let cached = symbols[position] {
                return cached
            }
            let value = ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments)
            symbols[position] = value
            return value
        }
        let exports = file.syntaxTree.tokens(viewMode: .sourceAccurate).compactMap { token -> Export? in
            guard case let .identifier(spelling) = token.tokenKind else { return nil }
            let name = spelling.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
            guard spellings.contains(name), let owner = Self.declaration(of: token), Self.authorOwnsName(owner),
                  let symbol = resolve(token), symbol.isIndependentDeclarationAtToken, symbol.isPublicAPI,
                  let module = symbol.components.first, let reason = names[module + "." + name],
                  !configuration.releasedSymbols.contains(symbol.preciseIdentifier),
                  Self.hasVisibleOwners(owner, resolve: resolve) else { return nil }
            let member = symbol.components.count > 2
            return Export(token: token, symbol: symbol, reason: reason, member: member)
        }
        let hasMembers = exports.contains(where: \.member)
        let witnesses = hasMembers ? Self.witnesses(path: path, arguments: compilerArguments) : []
        return exports.compactMap { item in
            guard !item.member || witnesses?.contains(item.symbol.preciseIdentifier) == false else { return nil }
            let name = item.symbol.components.joined(separator: ".")
            let location = Location(file: file, position: item.token.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: "Review new public API `\(name)`. \(item.reason)")
        }
    }
}

private extension RestrictedExportNameRule {
    struct Export {
        let token: TokenSyntax
        let symbol: ResolvedSymbolPath
        let reason: String
        let member: Bool
    }

    static func declaration(of token: TokenSyntax) -> DeclSyntax? {
        if let decl = token.parent?.as(DeclSyntax.self),
           decl.asProtocol((any NamedDeclSyntax).self)?.name.id == token.id {
            return decl
        }
        if let element = token.parent?.as(EnumCaseElementSyntax.self), element.name.id == token.id {
            return element.parent?.parent?.as(DeclSyntax.self)
        }
        guard let pattern = token.parent?.as(IdentifierPatternSyntax.self),
              let binding = pattern.parent?.as(PatternBindingSyntax.self) else { return nil }
        return binding.parent?.parent?.as(DeclSyntax.self)
    }

    static func authorOwnsName(_ declaration: DeclSyntax) -> Bool {
        let ancestors = sequence(first: Syntax(declaration), next: \.parent)
        for node in ancestors {
            if node.is(ClosureExprSyntax.self) || node.is(CodeBlockSyntax.self) {
                return false
            }
            let attrs = node.asProtocol((any WithAttributesSyntax).self)?.attributes
            if attrs?.contains(where: { attribute in
                guard let attr = attribute.as(AttributeSyntax.self) else { return true }
                let name = attr.attributeName.trimmedDescription
                if ["MainActor", "Swift.MainActor"].contains(name) {
                    return false
                }
                let migration = ["deprecated", "renamed", "unavailable", "obsoleted"]
                return name != "available" || migration.contains(where: attr.trimmedDescription.contains)
            }) == true {
                return false
            }
            let modifiers = node.asProtocol((any WithModifiersSyntax).self)?.modifiers
            if modifiers?.contains(where: { ["override", "dynamic"].contains($0.name.text) }) == true {
                return false
            }
        }
        return true
    }

    static func hasVisibleOwners(
        _ declaration: DeclSyntax, resolve: (TokenSyntax) -> ResolvedSymbolPath?
    ) -> Bool {
        let owners = sequence(first: Syntax(declaration), next: \.parent).dropFirst()
        for owner in owners {
            if let ext = owner.as(ExtensionDeclSyntax.self) {
                guard let tokens = qualifiedName(ext.extendedType), let last = tokens.last,
                      let symbol = resolve(last), symbol.components.count == tokens.count + 1,
                      tokens.allSatisfy({ resolve($0)?.isPublicAPI == true }) else { return false }
            } else if let named = owner.asProtocol((any NamedDeclSyntax).self),
                      resolve(named.name)?.isPublicAPI != true {
                return false
            }
        }
        return true
    }

    static func qualifiedName(_ type: TypeSyntax) -> [TokenSyntax]? {
        if let simple = type.as(IdentifierTypeSyntax.self), simple.genericArgumentClause == nil {
            return [simple.name]
        }
        if let member = type.as(MemberTypeSyntax.self), member.genericArgumentClause == nil,
           let base = qualifiedName(member.baseType) {
            return base + [member.name]
        }
        return nil
    }

    static func witnesses(path: URL, arguments: [String]) -> Set<String>? {
        guard !arguments.contains(where: { $0 == "-filelist" || $0.hasPrefix("@") || $0.hasSuffix(".SwiftFileList") })
        else { return nil }
        let sources = Set(arguments.filter { $0.hasSuffix(".swift") })
        guard sources.contains(path.filepath) else { return nil }
        var result = Set<String>()
        for source in sources {
            let url = URL(fileURLWithPath: source)
            guard let usrs = url.relatedDeclarationUSRs(compilerArguments: arguments, matching: { entity in
                guard let refs = entity.value["key.related"] as? [[String: any SourceKitRepresentable]]
                else { return false }
                return refs.contains { ref in
                    guard let kind = ref["key.kind"] as? String else { return false }
                    return kind.hasPrefix("source.lang.swift.ref.function.") ||
                        kind.hasPrefix("source.lang.swift.ref.var.") ||
                        kind == "source.lang.swift.ref.associatedtype"
                }
            }) else { return nil }
            result.formUnion(usrs)
        }
        return result
    }
}
