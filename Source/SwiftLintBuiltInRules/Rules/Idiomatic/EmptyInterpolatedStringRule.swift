import SwiftLintCore

struct EmptyInterpolatedStringRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "empty_interpolated_string",
        name: "Empty Interpolated String",
        description: "Remove interpolations of an empty string when the surrounding string has the same value",
        rationale: """
            The default interpolation of an empty `String` adds no characters. The analyzer reparses the
            surrounding source and compares the resulting UTF-8 bytes. It checks ordinary, single-line
            strings in bindings, assignments and returns that contain one interpolation, and preserves
            comments and overloaded interpolation methods.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            #"func f() -> String { "a\("x")b" }"#,
            #"func f() { print("a\("")b") }"#,
        ]),
        triggeringExamples: #examples([
            #"func f() -> String { "a↓\("")b" }"#,
            #"func f() { let s = "↓\("")!"; print(s) }"#,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: file.path, ruleID: Self.identifier).print()
            return []
        }
        return StaticStringInterpolation.positions(in: file, compilerArguments: compilerArguments, matchingEmpty: true)
            .map {
                StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                               location: Location(file: file, position: $0))
            }
    }
}
