import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ShadowedStandardLibraryNameRule: RestrictedSymbolRule {
    var configuration = ShadowedStandardLibraryNameConfiguration()

    private static let exampleConfig = ["names": ["Swift.String": "Client code uses String for native text"]]

    static let description = RuleDescription(
        identifier: "shadowed_standard_library_name",
        name: "Shadowed Standard Library Name",
        description: "Avoid exporting a type or global binding that shadows a protected Swift standard library name",
        rationale: """
            Configure names as a small mapping from Swift.Name to the reason clients rely on that name.
            For example, an exported String or a global constant named print may hide the standard spelling
            at consumer call sites. Both the exported symbol and the standard type or free function are
            resolved in the compilation context. Local and nested names, forwarding type aliases, SPI and
            intentional function overloads are exempt.
            """,
        kind: .style,
        nonTriggeringExamples: ["struct String {}".asExample(configuration: exampleConfig)],
        triggeringExamples: ["public struct ↓String {}".asExample(configuration: exampleConfig)],
        requiresFileOnDisk: true
    )

    static func acceptsSymbolPath(componentCount: Int) -> Bool { componentCount == 2 }

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let names = configuration.names.alternatives
        guard names.isNotEmpty, let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let candidates = file.syntaxTree.tokens(viewMode: .sourceAccurate).compactMap { token -> Export? in
            guard let name = Identifier(token)?.name, let reason = names["Swift." + name],
                  Self.isPublicDeclarationName(token),
                  let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments),
                  symbol.isPublicAPI, symbol.isIndependentDeclarationAtToken, symbol.components.count == 2,
                  symbol.components.first != "Swift" else { return nil }
            return Export(token: token, name: name, usr: symbol.preciseIdentifier, reason: reason)
        }
        guard candidates.isNotEmpty else { return [] }
        let library = Self.standardSymbols(file: file, path: path, compilerArguments: compilerArguments)
        return candidates.compactMap { candidate in
            guard let usrs = library[candidate.name], usrs.contains(where: { $0 != candidate.usr }) else { return nil }
            let location = Location(file: file, position: candidate.token.positionAfterSkippingLeadingTrivia)
            let reason = "This public name shadows `Swift.\(candidate.name)`. \(candidate.reason)"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private extension ShadowedStandardLibraryNameRule {
    struct Export {
        let token: TokenSyntax
        let name: String
        let usr: String
        let reason: String
    }

    static func isPublicDeclarationName(_ token: TokenSyntax) -> Bool {
        let declaration: DeclSyntax?
        if let pattern = token.parent?.as(IdentifierPatternSyntax.self),
           let binding = pattern.parent?.as(PatternBindingSyntax.self) {
            declaration = binding.parent?.parent?.as(DeclSyntax.self)
        } else {
            declaration = token.parent?.as(DeclSyntax.self)
            guard declaration?.asProtocol((any NamedDeclSyntax).self)?.name.id == token.id,
                  declaration?.is(FunctionDeclSyntax.self) == false, declaration?.is(TypeAliasDeclSyntax.self) == false
            else { return false }
        }
        guard let modifiers = declaration?.asProtocol((any WithModifiersSyntax).self)?.modifiers else { return false }
        return modifiers.contains { [.keyword(.public), .keyword(.open)].contains($0.name.tokenKind) }
    }

    static func standardSymbols(
        file: SwiftLintFile, path: URL, compilerArguments: [String]
    ) -> [String: Set<String>] {
        guard compilerArguments.contains(path.filepath) else { return [:] }
        let suffix = "\nprivate let _ = Swift."
        let source = file.contents + suffix
        // The one-shot request supplies its own source and does not open or modify the caller's editor document.
        let request = Request.customRequest(request: [
            "key.request": UID("source.request.codecomplete"),
            "key.name": path.filepath,
            "key.sourcefile": path.filepath,
            "key.compilerargs": compilerArguments,
            "key.sourcetext": source,
            "key.offset": Int64(source.utf8.count),
        ])
        guard let response = try? request.sendIfNotDisabled(),
              let results = response["key.results"] as? [[String: any SourceKitRepresentable]] else { return [:] }
        let kinds = ["struct", "class", "enum", "protocol", "typealias", "function.free"]
        let eligible = Set(kinds.map { "source.lang.swift.decl." + $0 })
        var symbols = [String: Set<String>]()
        for result in results {
            guard result["key.modulename"]?.isEqualTo("Swift") == true, let kind = result["key.kind"] as? String,
                  eligible.contains(kind), let spelling = result["key.name"] as? String,
                  let name = spelling.split(separator: "(").first,
                  let usr = result["key.associated_usrs"] as? String, usr.isNotEmpty else { continue }
            symbols[String(name), default: []].insert(usr)
        }
        return symbols
    }
}
