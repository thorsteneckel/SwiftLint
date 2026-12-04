import SwiftLintCore

@AutoConfigParser
struct TransportDateFormatConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<TransportDateFormatterTimeZoneRule>(.warning)
    @ConfigurationElement(key: "transport_formats")
    private(set) var transportFormats = Set<String>()
}
