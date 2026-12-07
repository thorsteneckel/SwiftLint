import SwiftLintCore

@AutoConfigParser
struct ExternalCitadelCommandConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "external_source_usrs")
    private(set) var externalSourceUSRs: Set<String> = []
}
