import SwiftLintCore

struct DeprecatedInlineRuleAliasRule: OptInRule, SourceKitFreeRule {
    var configuration = SeverityConfiguration<Self>(.warning)
    private static let deprecatedAliases = builtInRules.reduce(into: Set<String>()) { aliases, rule in
        aliases.formUnion(rule.description.deprecatedAliases)
    }

    static let description = RuleDescription(
        identifier: "deprecated_inline_rule_alias",
        name: "Deprecated Inline Rule Alias",
        description: "Review deprecated built-in rule aliases in SwiftLint source commands",
        rationale: """
            SwiftLint reports deprecated rule aliases when they actually suppress a violation. This optional
            advisory also checks valid source commands that do not suppress a violation. It compares identifiers
            in parsed enable and disable commands with the deprecated aliases in the running built-in rule registry,
            including commands with `next`, `this`, or `previous` modifiers. A command containing multiple aliases
            is reported once. The check cannot determine whether a command is effective; an effective alias may
            also cause SwiftLint's existing deprecation warning.

            This rule uses SwiftLint's command parser, which currently recognizes commands in line comments, and
            ignores invalid commands, strings, block comments, and documentation comments. It considers all
            syntactically present conditional-compilation branches. It does not inspect YAML or aliases supplied by
            external rules. Normal disable commands can suppress this rule. No automatic correction is provided.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "// swiftlint:disable:next shorthand_optional_binding",
            "// swiftlint:enable redundant_self",
            "// swiftlint:disable all",
            "// swiftlint:invalid if_let_shadowing",
            "// swiftlint:disable",
            "/* swiftlint:disable if_let_shadowing */",
            "/// swiftlint:disable if_let_shadowing",
            "let text = \"swiftlint:disable if_let_shadowing\"",
        ]),
        triggeringExamples: #examples([
            "// ↓swiftlint:disable if_let_shadowing",
            "// ↓swiftlint:enable if_let_shadowing",
            "// ↓swiftlint:disable:next if_let_shadowing",
            "// ↓swiftlint:disable:this if_let_shadowing",
            "// ↓swiftlint:disable:previous if_let_shadowing",
            "// ↓swiftlint:disable if_let_shadowing variable_name",
            "// ↓swiftlint:disable:next redundant_self_in_closure",
            "#if DEBUG\n// ↓swiftlint:disable:next if_let_shadowing\n#else\n// ↓swiftlint:enable variable_name\n#endif",
            "let emoji = \"😀\" // ↓swiftlint:disable:this if_let_shadowing".asExample(testWrappingInString: false),
        ]).skipDisableCommandTests()
    )

    func validate(file: SwiftLintFile) -> [StyleViolation] {
        file.commands.compactMap { command in
            guard command.action == .disable || command.action == .enable,
                  command.ruleIdentifiers.contains(where: {
                      Self.deprecatedAliases.contains($0.stringRepresentation)
                  }) else { return nil }
            return StyleViolation(
                ruleDescription: Self.description,
                severity: configuration.severity,
                location: Location(file: file.path, line: command.line, character: command.range?.lowerBound)
            )
        }
    }
}
