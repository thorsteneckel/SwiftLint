import Foundation
import SwiftLintCore
import SwiftSyntax

struct PublicDocCSummaryRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "public_docc_summary",
        name: "Public DocC Summary",
        description: "Start public API documentation with a summary before fields, examples, or discussion",
        rationale: """
            Clients use the first paragraph as the symbol's abstract. A parameter field, a heading, or
            a code example can document details without producing an abstract. Add a short sentence
            introducing the API before that content. Wrapped summaries, inline markup and either
            placement of the opening text in a block comment can all produce the same abstract.

            The analyzer checks attached documentation on publicly accessible declarations. Use
            `missing_docs` to require documentation on declarations that have no comment.
            """,
        kind: .style,
        nonTriggeringExamples: [
            "/// Returns the value.\n///\n/// - Returns: The value.\npublic func value() -> Int { 1 }".asExample(),
        ],
        triggeringExamples: [
            "/// - Returns: The value.\npublic func ↓value() -> Int { 1 }".asExample(),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        var resolutions = [AbsolutePosition: ResolvedSymbolPath]()
        func resolve(_ token: TokenSyntax) -> ResolvedSymbolPath? {
            let position = token.positionAfterSkippingLeadingTrivia
            if let cached = resolutions[position] { return cached }
            let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments)
            resolutions[position] = symbol
            return symbol
        }
        return CompiledDocComment.attached(in: file).compactMap { doc -> StyleViolation? in
            guard let markup = doc.markup(in: path, arguments: compilerArguments),
                  ["<Parameters>", "<ResultDiscussion>", "<ThrowsDiscussion>", "<Discussion>"]
                      .contains(where: markup.hasPrefix),
                  let symbol = resolve(doc.name), symbol.isPublicAPI,
                  Self.hasVisibleOwners(of: doc.name, resolving: resolve) else { return nil }
            let location = Location(file: file, position: doc.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private static func hasVisibleOwners(
        of token: TokenSyntax, resolving resolve: (TokenSyntax) -> ResolvedSymbolPath?
    ) -> Bool {
        guard let declaration = sequence(first: Syntax(token), next: \.parent)
            .first(where: { $0.is(DeclSyntax.self) }) else { return false }
        for owner in sequence(first: declaration, next: \.parent).dropFirst() {
            if let ext = owner.as(ExtensionDeclSyntax.self) {
                guard let names = qualifiedName(ext.extendedType), let last = names.last,
                      resolve(last)?.components.count == names.count + 1,
                      names.allSatisfy({ resolve($0)?.isPublicAPI == true }) else { return false }
            } else if let named = owner.asProtocol((any NamedDeclSyntax).self),
                      resolve(named.name)?.isPublicAPI != true {
                return false
            }
        }
        return true
    }

    private static func qualifiedName(_ type: TypeSyntax) -> [TokenSyntax]? {
        if let simple = type.as(IdentifierTypeSyntax.self), simple.genericArgumentClause == nil { return [simple.name] }
        guard let member = type.as(MemberTypeSyntax.self), member.genericArgumentClause == nil,
              let base = qualifiedName(member.baseType) else { return nil }
        return base + [member.name]
    }
}
