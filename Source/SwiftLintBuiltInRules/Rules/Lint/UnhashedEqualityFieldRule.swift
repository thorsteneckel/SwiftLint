import SwiftLintCore
import SwiftSyntax

struct UnhashedEqualityFieldRule: AnalyzerRule {
    var configuration = UnhashedEqualityFieldConfiguration()

    static let description = RuleDescription(
        identifier: "unhashed_equality_field",
        name: "Unhashed Equality Field",
        description: "Include independent equality fields in the hash for types configured to minimize collisions",
        rationale: """
            Put module-qualified struct names such as `Catalog.Key` under `checked_types` to review
            manual hash implementations. Comparing a field in equality while omitting it from hashing
            can make distinct keys collide. Swift permits these collisions. Leave types with an
            intentional trade-off outside this profile.

            For simple independent scalar fields, prefer synthesized Hashable when it matches the intended
            equality. Otherwise feed the equality components into the hasher in a consistent order, using
            the same normalization. Fields ignored by equality, such as a display label, may be omitted.
            This check has no requirement on numeric hash values across executions.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard configuration.checkedTypes.isNotEmpty, let path = file.path, let tree = file.foldedSyntaxTree
        else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = HashableFieldAnalysis.Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let context = HashableFieldAnalysis.Context(path: path, args: compilerArguments)
        return visitor.candidates.flatMap { type -> [StyleViolation] in
            guard let symbol = ResolvedSymbolPath(at: type.name, in: path, compilerArguments: compilerArguments),
                  configuration.checkedTypes.contains(symbol.components.joined(separator: ".")),
                  let fields = HashableFieldAnalysis.Fields(type, context: context),
                  let components = fields.manuallyHashed(context: context) else { return [] }
            let hashed = Set(components.map(\.usr))
            return fields.equal.keys.filter { !hashed.contains($0) }.compactMap { fields.stored[$0] }
                .sorted { $0.position < $1.position }
                .map { token in
                    let reason = "Equality compares `\(token.text)`; include it in hashing for this collision profile"
                    let location = Location(file: file, position: token.positionAfterSkippingLeadingTrivia)
                    return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                          location: location, reason: reason)
                }
        }
    }
}
