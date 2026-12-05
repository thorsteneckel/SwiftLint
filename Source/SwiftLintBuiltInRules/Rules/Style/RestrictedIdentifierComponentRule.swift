import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct RestrictedIdentifierComponentRule: AnalyzerRule {
    var configuration = RestrictedIdentifierComponentConfiguration()

    private static let exampleConfig = ["terms": ["legacy"]]

    static let description = RuleDescription(
        identifier: "restricted_identifier_component",
        name: "Restricted Identifier Component",
        description: "Use the project's vocabulary when a restricted word is a complete component of a compound name",
        rationale: """
            Configure `terms` with the words the project has decided to replace. The analyzer compares complete
            camel-case, acronym, underscore and numeric components. Set `case_sensitive` to preserve case.
            For example, the term legacy matches legacyValue and parseLegacyID, but not legacywardItem.
            This check concerns vocabulary. It does not interpret similar-looking Unicode characters as equal.

            The compiler verifies the authored declaration and its override or witness relationships. Generated
            source headers, .generated.swift files, inherited API names, externally named declarations and
            single-word names are skipped. A public API is checked only when the project explicitly lists its
            precise compiler symbol identifier in `migrating_symbols` after planning the source migration.
            Internal parameter names that are separate from their external labels may be reviewed independently.
            """,
        kind: .style,
        nonTriggeringExamples: [
            "func run() { let legacywardItem = 1; _ = legacywardItem }".asExample(configuration: exampleConfig),
        ],
        triggeringExamples: [
            "func run() { let ↓legacyItem = 1; _ = legacyItem }".asExample(configuration: exampleConfig),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.terms.isEmpty, let path = file.path, !Self.isGenerated(file) else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let filter = ProjectIdentifierComponents(terms: configuration.terms, caseSensitive: configuration.caseSensitive)
        lazy var inherited = Self.constrainedSymbols(path: path, arguments: compilerArguments)
        return file.syntaxTree.tokens(viewMode: .sourceAccurate).compactMap { token -> StyleViolation? in
            guard let word = filter.restrictedWord(in: token), Self.ownsSpelling(token),
                  let scope = Self.scope(of: token, path: path, arguments: compilerArguments) else { return nil }
            if scope == .declaration {
                guard let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments),
                      symbol.isIndependentDeclarationAtToken,
                      !symbol.isPublicAPI || configuration.migratingSymbols.contains(symbol.preciseIdentifier),
                      symbol.components.count <= 2 || inherited?.contains(symbol.preciseIdentifier) == false
                else { return nil }
            }
            let reason = "Review the configured identifier component `\(word)`"
            let location = Location(file: file, position: token.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private extension RestrictedIdentifierComponentRule {
    static func ownsSpelling(_ token: TokenSyntax) -> Bool {
        if let parameter = token.parent?.as(FunctionParameterSyntax.self) {
            return parameter.secondName?.id == token.id
        }
        if let pattern = token.parent?.as(IdentifierPatternSyntax.self), pattern.identifier.id == token.id {
            if let binding = pattern.parent?.as(OptionalBindingConditionSyntax.self) {
                return binding.initializer != nil
            }
            guard pattern.parent?.is(PatternBindingSyntax.self) == true else { return false }
        } else if let named = token.parent?.asProtocol((any NamedDeclSyntax).self), named.name.id == token.id {
            // The token names a type, function or type alias instead of a reference to it.
        } else if token.parent?.as(EnumCaseElementSyntax.self)?.name.id != token.id {
            return false
        }
        let declaration = sequence(first: Syntax(token), next: \.parent).first { $0.is(DeclSyntax.self) }
        guard let declaration else { return false }
        if declaration.asProtocol((any WithAttributesSyntax).self)?.attributes.isEmpty == false {
            return false
        }
        return declaration.asProtocol((any WithModifiersSyntax).self)?.modifiers.contains {
            ["override", "dynamic"].contains($0.name.text)
        } != true
    }

    enum DeclaredScope { case local, declaration }

    static func scope(of token: TokenSyntax, path: URL, arguments: [String]) -> DeclaredScope? {
        let offset = token.positionAfterSkippingLeadingTrivia.utf8Offset
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(offset), arguments: arguments
        )
        guard let result = try? request.sendIfNotDisabled(), result["key.offset"] as? Int64 == Int64(offset),
              path.matchesSourceKitFilePath(result["key.filepath"] as? String),
              result["key.decl_lang"] as? String == "source.lang.swift",
              result["key.overrides"] == nil, result["key.usr"] is String,
              let kind = result["key.kind"] as? String, kind.hasPrefix("source.lang.swift.decl.") else { return nil }
        return ["source.lang.swift.decl.var.local", "source.lang.swift.decl.var.parameter"].contains(kind)
            ? .local : .declaration
    }

    static func constrainedSymbols(path: URL, arguments: [String]) -> Set<String>? {
        guard !arguments.contains(where: { $0 == "-filelist" || $0.hasPrefix("@") || $0.hasSuffix(".SwiftFileList") })
        else { return nil }
        let files = Set(arguments.filter { $0.hasSuffix(".swift") })
        guard files.contains(path.filepath) else { return nil }
        var result = Set<String>()
        for file in files {
            let url = URL(fileURLWithPath: file)
            guard let related = url.relatedDeclarationUSRs(compilerArguments: arguments, matching: { entity in
                guard let links = entity.value["key.related"] as? [[String: any SourceKitRepresentable]]
                else { return false }
                return links.contains { link in
                    guard let kind = link["key.kind"] as? String else { return false }
                    return kind.hasPrefix("source.lang.swift.ref.function.") ||
                        kind.hasPrefix("source.lang.swift.ref.var.") || kind == "source.lang.swift.ref.associatedtype"
                }
            }) else { return nil }
            result.formUnion(related)
        }
        return result
    }

    static func isGenerated(_ file: SwiftLintFile) -> Bool {
        if file.path?.lastPathComponent.lowercased().hasSuffix(".generated.swift") == true {
            return true
        }
        return file.syntaxTree.firstToken(viewMode: .sourceAccurate)?.leadingTrivia.contains { piece in
            switch piece {
            case let .lineComment(text), let .blockComment(text):
                let markers = [
                    "@generated",
                    "<auto-generated",
                    "automatically generated",
                    "code generated by",
                    "generated by ",
                    "do not edit",
                ]
                return markers.contains(where: text.lowercased().contains)
            default: return false
            }
        } == true
    }
}
