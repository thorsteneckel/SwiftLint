import SwiftLintCore

@AutoConfigParser
struct InlineSwiftLintCommandConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "allowed_rules")
    private(set) var allowedRules: Set<String> = []
}
