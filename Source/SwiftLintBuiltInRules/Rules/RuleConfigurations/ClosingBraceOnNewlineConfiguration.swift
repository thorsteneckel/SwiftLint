import SwiftLintCore

@AutoConfigParser
struct ClosingBraceOnNewlineConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "allow_single_line")
    private(set) var allowSingleLine = true
    @ConfigurationElement(key: "allow_empty")
    private(set) var allowEmpty = true
}
