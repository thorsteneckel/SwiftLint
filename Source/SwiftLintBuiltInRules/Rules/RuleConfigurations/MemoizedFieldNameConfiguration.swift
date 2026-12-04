import SwiftLintCore

@AutoConfigParser
struct MemoizedFieldNameConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)

    @ConfigurationElement(key: "fields")
    private(set) var fields = Set<String>()
}
