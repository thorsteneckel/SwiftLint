import SourceKittenFramework
import SwiftLintCore

struct SQLKitExternalRawRule: AnalyzerRule {
    var configuration = SQLKitExternalRawConfiguration()

    static let description = RuleDescription(
        identifier: "sqlkit_external_raw",
        name: "SQLKit External Raw",
        description: "Review externally supplied raw SQL passed to SQLKit execution",
        rationale: """
            This analyzer checks a configured external String or SQLQueryString passed directly, or through
            supported immutable local aliases, to a configured SQLKit SQLDatabase.raw call followed by a supported
            terminal call. Both `external_source_usrs` and `sql_sink_usrs` are exact SourceKit USR lists and are
            empty by default.
            Concatenation is checked only when each `+` resolves to the Swift String operator.
            Interpolation is checked only for verified SQLKit unsafeRaw, raw and unlabeled String overloads.
            Other interpolation overloads remain unverified.
            When both SQLKit advisories have identical policies and report the same assembly, the more severe
            finding is retained, preferring assembly on a tie. The command-line tool applies this after baseline
            filtering.
            Otherwise this rule reports the visible assembly.
            Constant strings, finite constant mappings and `bind:` are excluded. Identifier quoting does not
            establish authorization to access a schema object. Only direct terminal calls or one immutable builder
            alias are followed, and calls nested in branches, loops, closures,
            do blocks, nested functions or conditional compilation are skipped, as are calls after a prior
            unconditional return. The containing function may itself never run. This is not general taint analysis,
            and absence of a finding does not prove safety. No correction is offered.
            """,
        kind: .lint,
        nonTriggeringExamples: ["let sql = \"SELECT 1\"".asExample()],
        triggeringExamples: [],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.externalSourceUSRs.isEmpty, !configuration.sqlSinkUSRs.isEmpty else { return [] }
        let positions = SQLKitExternalFlow(
            file: file, compilerArguments: compilerArguments,
            sourceUSRs: configuration.externalSourceUSRs, sinkUSRs: configuration.sqlSinkUSRs
        ).classifications().map { $0.assembly ?? $0.sink }
        return Array(Set(positions)).sorted().map { position in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, byteOffset: ByteCount(position)))
        }
    }
}
