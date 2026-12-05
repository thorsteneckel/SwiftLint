import SwiftLintCore

@AutoConfigParser
struct RequiredEnvironmentValueConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<RequiredEnvironmentValueRule>(.warning)
    @ConfigurationElement(key: "required_keys")
    private(set) var requiredKeys = Set<String>()
}
