import SwiftLintCore

@AutoConfigParser
struct FluentEmptyStringPolicyConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "equivalent_field_usrs")
    private(set) var equivalentFieldUSRs: Set<String> = []
}
