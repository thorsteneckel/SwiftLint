import SwiftLintCore

@AutoConfigParser
struct HardcodedPasswordArgumentConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "additional_calls")
    private(set) var additionalCalls = Set<String>()
    @ConfigurationElement(key: "allowed_placeholders")
    private(set) var allowedPlaceholders = Set<String>()
    @ConfigurationElement(key: "excluded_directories")
    private(set) var excludedDirectories: Set<String> = ["Tests"]
}
