import SwiftLintCore

@AutoConfigParser  // swiftlint:disable:next type_name
struct DependentRuleMessageExpectationConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "fixed_message_sources")
    private(set) var fixedMessageSources = Set<String>()
}
