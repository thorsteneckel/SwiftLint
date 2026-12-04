import SwiftLintCore

@AutoConfigParser
struct LazyRangeMapToSetConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "minimum_count", postprocessor: { $0 = max(1, $0) })
    private(set) var minimumCount = 4096
}
