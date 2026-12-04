import SwiftLintCore

@AutoConfigParser
struct RuleMessageExpectationConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<DependentRuleMessageExpectationRule>(.warning)
    @ConfigurationElement(key: "fixed_message_sources")
    private(set) var fixedMessageSources = Set<String>()
}
