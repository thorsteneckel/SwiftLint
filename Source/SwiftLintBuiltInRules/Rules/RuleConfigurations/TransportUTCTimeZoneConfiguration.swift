import SwiftLintCore

@AutoConfigParser
struct TransportUTCTimeZoneConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<TransportUTCTimeZoneRule>(.warning)
    @ConfigurationElement(key: "utc_formats")
    private(set) var utcFormats = Set<String>()
}
