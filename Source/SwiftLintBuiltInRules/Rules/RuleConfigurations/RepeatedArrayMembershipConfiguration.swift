import SwiftLintCore

@AutoConfigParser
struct RepeatedArrayMembershipConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning

    /// Tune this candidate threshold against measurements of the target workload.
    @ConfigurationElement(key: "minimum_elements")
    private(set) var minimumElements = 8

    /// Minimum number of distinct membership call sites using the same private constant.
    @ConfigurationElement(key: "minimum_uses")
    private(set) var minimumUses = 3
}
