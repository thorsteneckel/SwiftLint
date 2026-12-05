import SwiftLintCore

struct RedundantScalarLiteralInitializerRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_scalar_literal_initializer",
        name: "Redundant Scalar Literal Initializer",
        description: "Omit a standard scalar initializer when the literal already has the same type and value",
        rationale: """
            A type name surrounding a literal can be the only information selecting its numeric width or
            an enclosing overload. The analyzer type-checks the plain literal where the initializer occurs
            and verifies each enclosing single-argument call's declaration and result before reporting.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f() { let n = UInt8(1); print(n) }",
            "func f() { let n = Int(1.75); print(n) }",
        ]),
        triggeringExamples: #examples([
            "func f() { let n = ↓Int(1); print(n) }",
            "func f() { let n: UInt8 = ↓UInt8(1); print(n) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: file.path, ruleID: Self.identifier).print()
            return []
        }
        return StandardScalarConversion.positions(
            in: file, arguments: compilerArguments, matching: StandardScalarConversion.isLiteral
        ).map {
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: $0))
        }
    }
}
