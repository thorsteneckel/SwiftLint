import SwiftLintCore

struct InterpolatedStringLiteralRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "interpolated_string_literal",
        name: "Interpolated String Literal",
        description: "Write static text directly when interpolating a string literal would produce the same bytes",
        rationale: """
            A static string inside a standard interpolation can be folded into the enclosing literal.
            The analyzer checks one nonempty interpolated literal in a single-line binding, assignment
            or return. It reparses the suggested text with the original delimiters and compares the UTF-8
            bytes, including escapes. Comments and custom interpolation methods are preserved.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            #"func f() -> String { "a\("")b" }"#,
            #"func f() { print("a\("text")b") }"#,
        ]),
        triggeringExamples: #examples([
            #"func f() -> String { "a↓\("x")b" }"#,
            #"func f() { let s = "↓\("hi")!"; print(s) }"#,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: file.path, ruleID: Self.identifier).print()
            return []
        }
        return StaticStringInterpolation.positions(in: file, compilerArguments: compilerArguments, matchingEmpty: false)
            .map {
                StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                               location: Location(file: file, position: $0))
            }
    }
}
