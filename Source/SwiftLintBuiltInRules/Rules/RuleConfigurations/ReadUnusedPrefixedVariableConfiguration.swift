import SwiftLintCore

@AutoConfigParser
struct ReadUnusedPrefixedVariableConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(
        key: "unused_prefixes",
        documentation: "Case-sensitive prefixes reserved for intentionally unused local variables."
    )
    private(set) var unusedPrefixes = ["_"]
}
