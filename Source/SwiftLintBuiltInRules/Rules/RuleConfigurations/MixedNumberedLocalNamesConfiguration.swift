import SwiftLintCore

@AutoConfigParser
struct MixedNumberedLocalNamesConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "excluded_stems")
    private(set) var excludedStems: Set<String> = []
}
