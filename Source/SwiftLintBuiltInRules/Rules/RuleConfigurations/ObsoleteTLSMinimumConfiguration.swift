import SwiftLintCore

@AutoConfigParser
struct ObsoleteTLSMinimumConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "require_tls_1_3")
    private(set) var requireTLS13 = false
}
