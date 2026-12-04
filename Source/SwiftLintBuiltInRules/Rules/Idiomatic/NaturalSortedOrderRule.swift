import SwiftLintCore

struct NaturalSortedOrderRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "natural_sorted_order",
        name: "Natural Sorted Order",
        description: "Use `sorted()` when the comparison already specifies the standard ascending order",
        rationale: """
            A comparison such as `{ $0 < $1 }` repeats the default ordering of `sorted()`. The analyzer checks
            calls on named sequences and verifies the explicit comparison and both method overloads with SourceKit.
            Sorting by a field, descending order, captured values, and custom operators can express different behavior.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func sort(_ values: [Int]) -> [Int] { values.sorted { $0 > $1 } }",
            "func sort(_ values: [String]) -> [String] { values.sorted { $0.count < $1.count } }",
        ]),
        triggeringExamples: #examples([
            "func sort(_ values: [Int]) -> [Int] { values.↓sorted { $0 < $1 } }",
            "func sort(_ values: [String]) -> [String] { values.↓sorted(by: <) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: file.path, ruleID: Self.identifier).print()
            return []
        }
        let positions = NaturalOrderComparison.positions(
            in: file, compilerArguments: compilerArguments, members: ["sorted"]
        )
        return positions.map {
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: $0))
        }
    }
}
