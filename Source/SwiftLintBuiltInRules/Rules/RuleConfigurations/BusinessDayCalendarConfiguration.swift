import SwiftLintCore

@AutoConfigParser
struct BusinessDayCalendarConfiguration<Parent: Rule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "business_types")
    private(set) var businessTypes = Set<String>()
}
