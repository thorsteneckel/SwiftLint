import SwiftLintCore

struct InlineSwiftLintCommandRule: OptInRule, SourceKitFreeRule {
    var configuration = InlineSwiftLintCommandConfiguration()

    static let description = RuleDescription(
        identifier: "inline_swiftlint_command",
        name: "Inline SwiftLint Command",
        description: "Review SwiftLint enable and disable commands in source comments",
        rationale: """
            A project may choose to manage rule exceptions outside source files. This optional advisory reports
            parsed SwiftLint enable and disable commands, including single-line modifiers, unless every identifier
            in the command is listed in `allowed_rules`. The list is empty by default. The special identifier `all`
            is allowed only when it is explicitly listed; allowing it permits a command affecting every rule.
            A mixed command is reported once if any of its identifiers is not allowed. The `disable all` case
            overlaps dedicated disable-all policies; this rule also checks specific identifiers and enable commands.

            This rule uses SwiftLint's own command parser, which currently recognizes commands in line comments.
            It does not interpret arbitrary text, invalid commands, block comments, or documentation comments.
            Commands in all syntactically present conditional-compilation branches are considered. SwiftLint's
            normal disable mechanism can also suppress this rule, so it is not a tamper-proof policy enforcement
            mechanism. File exclusions and configuration remain available for intentional exceptions; no command
            is automatically removed. When non-ASCII text precedes a command on the same line, the command parser
            on this branch may report an incorrect column; the shared UTF-16 location fix addresses this separately.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "let text = \"swiftlint:disable unused_import\"",
            "/* swiftlint:disable unused_import */",
            "/// swiftlint:disable unused_import",
            "// swiftlint:invalid unused_import",
            "// swiftlint:disable",
            "// swiftlint:disable unused_import".asExample(configuration: ["allowed_rules": ["unused_import"]]),
            "// swiftlint:enable unused_import".asExample(configuration: ["allowed_rules": ["unused_import"]]),
            "// swiftlint:disable all".asExample(configuration: ["allowed_rules": ["all"]]),
        ]),
        triggeringExamples: #examples([
            "// ↓swiftlint:disable unused_import",
            "// ↓swiftlint:enable unused_import",
            "// ↓swiftlint:disable:next unused_import",
            "// ↓swiftlint:disable:this unused_import",
            "// ↓swiftlint:disable:previous unused_import",
            "// ↓swiftlint:disable all",
            "// ↓swiftlint:disable unused_import force_try"
                .asExample(configuration: ["allowed_rules": ["unused_import"]]),
            "// ↓swiftlint:disable all".asExample(configuration: ["allowed_rules": ["unused_import"]]),
            "#if DEBUG\n// ↓swiftlint:disable:next unused_import\n#else\n// ↓swiftlint:enable force_try\n#endif",
        ]).skipDisableCommandTests()
    )

    func validate(file: SwiftLintFile) -> [StyleViolation] {
        file.commands.compactMap { command in
            guard (command.action == .disable || command.action == .enable),
                  command.ruleIdentifiers.contains(where: {
                      !configuration.allowedRules.contains($0.stringRepresentation)
                  }) else { return nil }
            return StyleViolation(
                ruleDescription: Self.description,
                severity: configuration.severity,
                location: Location(file: file.path, line: command.line, character: command.range?.lowerBound)
            )
        }
    }
}
