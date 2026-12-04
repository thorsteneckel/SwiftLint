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
        let visibility = PublicDocCVisibility(path: path, arguments: compilerArguments)
        return CompiledDocComment.attached(in: file).compactMap { doc -> StyleViolation? in
            guard let markup = doc.markup(in: path, arguments: compilerArguments),
                  ["<Parameters>", "<ResultDiscussion>", "<ThrowsDiscussion>", "<Discussion>"]
                      .contains(where: markup.hasPrefix),
                  visibility.isPublicDeclaration(doc.name) else { return nil }
            let location = Location(file: file, position: doc.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}
