import SwiftLintCore

@AutoConfigParser  // swiftlint:disable:next type_name
struct UninformativeRuleDescriptionConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "maximum_summary_words")
    private(set) var maximumSummaryWords = 0
}
