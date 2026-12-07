import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct SQLKitExternalAssemblyRule: AnalyzerRule {
    var configuration = SQLKitExternalAssemblyConfiguration()

    static let description = RuleDescription(
        identifier: "sqlkit_external_assembly",
        name: "SQLKit External Assembly",
        description: "Review external values assembled into SQLKit raw queries",
        rationale: """
            This opt-in analyzer requires exact SourceKit USRs in both `external_source_usrs` and `sql_sink_usrs`.
            The former identifies external String values. The latter identifies SQLKit SQLDatabase.raw overloads.
            Both lists are empty by default. It follows supported direct expressions and immutable local aliases
            backwards from a configured raw builder with a direct SQLKit `run`, `all` or `first` call and reports
            visible dynamic assembly once. It does not prove that the containing function runs. Calls nested in
            branches, loops, closures, nested functions or conditional compilation are skipped, as are calls after a
            prior unconditional return or throw. `bind:` and fixed literals are excluded.
            Direct calls and one immutable builder alias are supported.
            Concatenation is checked only when each `+` resolves to the Swift String operator.
            Interpolation is checked only for verified SQLKit unsafeRaw, raw and unlabeled String overloads.
            Other interpolation overloads remain unverified.
            This is not a general taint analysis: reassignment, branches, closures, other calls and cross-function
            flow are not followed. Unreported code is not necessarily safe. No correction is offered.
            """,
        kind: .lint,
        nonTriggeringExamples: ["let sql = \"SELECT 1\"".asExample()],
        triggeringExamples: [],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.externalSourceUSRs.isEmpty, !configuration.sqlSinkUSRs.isEmpty else { return [] }
        return SQLKitExternalFlow(
            file: file, compilerArguments: compilerArguments,
            sourceUSRs: configuration.externalSourceUSRs, sinkUSRs: configuration.sqlSinkUSRs
        ).assemblyPositions().map {
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, byteOffset: ByteCount($0)))
        }
    }
}
