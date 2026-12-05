import SwiftLintCore

@AutoConfigParser
struct EnvironmentKeySpellingConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "expected_keys")
    private(set) var expectedKeys = Set<String>()
}
