import SwiftLintCore
import SwiftSyntax

struct PublicDocCFieldOrderRule: AnalyzerRule {
    var configuration = PublicDocCFieldOrderConfiguration()

    static let description = RuleDescription(
        identifier: "public_docc_field_order",
        name: "Public DocC Field Order",
        description: "Use the project's order for structured fields when documenting errors on a public function",
        rationale: """
            Some teams group parameters, returned values and errors in this order. Enable this rule to adopt
            that convention, or configure `order` as a permutation of parameters, returns and throws. The
            analyzer checks public function documentation that has a summary, a Throws field and at least one
            other structured field. The source order is compared only after the compiler verifies each
            field's role. Free-form headings, code examples and external tutorials are outside this policy.
            Use public_docc_summary to check for a missing abstract and docc_return_before_parameter for its
            compact parameter/return-only profile. The analyzer leaves the actual documentation in place.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "/// Counts.\n/// - Returns: A value.\n/// - Throws: An error.\npublic func f() throws -> Int { 4 }",
        ]),
        triggeringExamples: #examples([
            "/// Counts.\n/// - Throws: An error.\n/// ↓- Returns: A value.\npublic func f() throws -> Int { 4 }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visibility = PublicDocCVisibility(path: path, arguments: compilerArguments)
        return CompiledDocComment.attached(in: file).compactMap { doc in
            guard doc.name.parent?.is(FunctionDeclSyntax.self) == true else { return nil }
            let candidates = DocCOrderedField.candidates(in: doc)
            guard candidates.contains(where: { $0.field == .throws }),
                  DocCOrderedField.firstInversion(in: candidates, order: configuration.order) != nil,
                  let markup = doc.markup(in: path, arguments: compilerArguments), markup.hasPrefix("<Abstract>"),
                  markup.contains("<ThrowsDiscussion>"), visibility.isPublicDeclaration(doc.name),
                  ResolvedSymbolPath(at: doc.name, in: path, compilerArguments: compilerArguments)?
                    .isIndependentDeclarationAtToken == true else { return nil }
            let fields = candidates.filter { candidate in
                candidate.verified(in: doc, file: file, arguments: compilerArguments)
            }
            guard fields.contains(where: { $0.field == .throws }),
                  let misplaced = DocCOrderedField.firstInversion(in: fields, order: configuration.order)
            else { return nil }
            let reason = "Follow the configured DocC field order: " + configuration.order.map(\.rawValue)
                .joined(separator: ", ")
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: misplaced.position), reason: reason)
        }
    }
}
