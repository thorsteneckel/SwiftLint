import SwiftLintCore

struct NaturalMinMaxOrderRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "natural_min_max_order",
        name: "Natural Min Max Order",
        description: "Use `min()` or `max()` when the comparison already specifies the standard ascending order",
        rationale: """
            A predicate that simply compares its first element to its second with `<` repeats the natural ordering
            used by `min()` and `max()`. The analyzer checks the predicate on a named sequence, resolves the explicit
            standard method and comparator, and verifies the parameterless method in the same compilation context.
            A comparison by a derived key or in reverse order can choose a different element.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func highest(_ values: [Int]) -> Int? { values.min { $0 > $1 } }",
            "func longest(_ values: [String]) -> String? { values.max { $0.count < $1.count } }",
        ]),
        triggeringExamples: #examples([
            "func lowest(_ values: [Int]) -> Int? { values.↓min { $0 < $1 } }",
            "func highest(_ values: [Double]) -> Double? { values.↓max(by: <) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: file.path, ruleID: Self.identifier).print()
            return []
        }
        let positions = NaturalOrderComparison.positions(
            in: file, compilerArguments: compilerArguments, members: ["min", "max"]
        )
        return positions.map {
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: $0))
        }
    }
}
