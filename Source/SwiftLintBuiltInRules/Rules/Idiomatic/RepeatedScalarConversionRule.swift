import SwiftLintCore
import SwiftSyntax

struct RepeatedScalarConversionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "repeated_scalar_conversion",
        name: "Repeated Scalar Conversion",
        description: "Remove an outer scalar conversion when the inner conversion already has the desired type",
        rationale: """
            A repeated standard scalar conversion can add an identity initializer around an existing conversion.
            Removing that outer call preserves the inner conversion, including any numeric range or rounding
            behavior. The analyzer verifies the types, overloads and original argument in the edited context.
            Optional parsers, user-defined initializers and single-pass sequences need separate reasoning.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ x: UInt8) -> Int { Int(UInt16(x)) }",
            "func f(_ s: String) -> Int? { Int(String(s)) }",
        ]),
        triggeringExamples: #examples([
            "func f(_ n: UInt8) -> Int { ↓Int(Int(n)) }",
            "func f(_ s: String) -> String { ↓String(String(s)) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: file.path, ruleID: Self.identifier).print()
            return []
        }
        let positions = StandardScalarConversion.positions(in: file, arguments: compilerArguments) {
            $0.is(FunctionCallExprSyntax.self)
        }
        return positions.map {
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: $0))
        }
    }
}
