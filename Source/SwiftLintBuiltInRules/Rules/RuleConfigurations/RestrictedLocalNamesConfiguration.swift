import SwiftLintCore

@AutoConfigParser
struct RestrictedLocalNamesConfiguration<Parent: Rule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "restricted_names")
    private(set) var restrictedNames: [String] = []
}
