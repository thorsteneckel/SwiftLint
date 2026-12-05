import SwiftLintCore
import SwiftSyntax

struct ScalarIdentityConversionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "scalar_identity_conversion",
        name: "Scalar Identity Conversion",
        description: "Use a named scalar value directly when a standard initializer returns that same value and type",
        rationale: """
            Standard same-type fixed-width integer, floating-point, Boolean, and String initializers preserve
            their value. The analyzer resolves the selected initializer and type-checks the unwrapped variable
            in its original context. Bridging, optional parsing, numeric conversions, rounding, and custom
            constructors can change the result or perform additional work.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ x: UInt8) -> Int { Int(x) }",
            "func f(_ s: String) -> Int? { Int(s) }",
        ]),
        triggeringExamples: #examples([
            "func f(_ n: Int) -> Int { ↓Int(n) }",
            "func f(_ s: String) -> String { ↓String(s) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: file.path, ruleID: Self.identifier).print()
            return []
        }
        let positions = StandardScalarConversion.positions(in: file, arguments: compilerArguments) {
            $0.is(DeclReferenceExprSyntax.self)
        }
        return positions.map {
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: $0))
        }
    }
}
