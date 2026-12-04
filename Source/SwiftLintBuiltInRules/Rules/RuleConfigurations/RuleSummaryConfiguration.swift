import SwiftLintCore

@AutoConfigParser
struct RuleSummaryConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<UninformativeRuleDescriptionRule>(.warning)
    @ConfigurationElement(key: "maximum_summary_words")
    private(set) var maximumSummaryWords = 0
}
