import SwiftLintCore
import SwiftSyntax

struct EmptyPublicDocBlockRule: AnalyzerRule {
    var configuration = EmptyPublicDocBlockConfiguration()

    static let description = RuleDescription(
        identifier: "empty_public_doc_block",
        name: "Empty Public Documentation Block",
        description: "Document required public APIs when their attached documentation block is empty",
        rationale: """
            Enable this profile on targets that require public API documentation. An empty documentation
            block or empty mixed block/line group leaves the reader without an abstract or other content.
            The compiler verifies the public declaration, its owners, and inherited contracts. The separate
            empty_doc_line_comment rule handles groups consisting solely of documentation line comments.

            For externally authored symbol documentation, list the project's generated DocC symbol JSON pages
            under `external_symbol_pages`. Use absolute paths or paths relative to SwiftLint's working directory.
            Only pages with the same precise symbol identifier and actual abstract or discussion content count.
            If a configured page is unavailable, the analyzer leaves the documentation status unresolved.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "/** A client for the service. */\npublic struct Client {}",
            "/** */\nstruct PrivateDetail {}",
            "///\npublic struct LineOnly {}",
        ]),
        triggeringExamples: #examples([
            "/** */\npublic struct ↓Client {}",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let candidates = CompiledDocComment.attached(in: file).filter { doc in
            doc.comments.contains { $0.text.hasPrefix("/**") } && doc.lines.allSatisfy(\.text.isEmpty)
        }
        guard !candidates.isEmpty, let external = ExternalDocCSymbolPages(paths: configuration.externalSymbolPages)
        else { return [] }
        let visibility = PublicDocCVisibility(path: path, arguments: compilerArguments)
        return candidates.compactMap { doc in
            guard let symbol = ResolvedSymbolPath(at: doc.name, in: path, compilerArguments: compilerArguments),
                  symbol.isIndependentDeclarationAtToken, visibility.isPublicDeclaration(doc.name),
                  external.content[symbol.preciseIdentifier] == nil,
                  let markup = doc.markup(in: path, arguments: compilerArguments), markup.isEmpty else { return nil }
            let location = Location(file: file, position: doc.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}
