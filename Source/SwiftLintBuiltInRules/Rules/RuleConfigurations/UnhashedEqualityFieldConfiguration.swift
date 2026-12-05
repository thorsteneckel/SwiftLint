import SwiftLintCore

@AutoConfigParser
struct UnhashedEqualityFieldConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "checked_types")
    private(set) var checkedTypes = Set<String>()
}
