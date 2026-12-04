import SwiftLintCore

@AutoConfigParser
struct ISOUTCNormalizationConfiguration<Parent: Rule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "rfc3339_input_sources")
    private(set) var rfc3339InputSources = Set<String>()
}
