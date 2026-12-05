import SwiftLintCore

@AutoConfigParser
struct TransportDateFormatConfiguration<Parent: Rule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "transport_formats")
    private(set) var transportFormats = Set<String>()
}
