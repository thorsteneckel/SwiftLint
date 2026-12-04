import SwiftLintCore

@AutoConfigParser
struct ISOUTCNormalizationConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<RedundantISOUTCNormalizationRule>(.warning)
    @ConfigurationElement(key: "rfc3339_input_sources")
    private(set) var rfc3339InputSources = Set<String>()
}
