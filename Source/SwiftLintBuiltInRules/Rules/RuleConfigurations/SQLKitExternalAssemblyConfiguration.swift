import SwiftLintCore

@AutoConfigParser
struct SQLKitExternalAssemblyConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "external_source_usrs")
    private(set) var externalSourceUSRs: Set<String> = []
    @ConfigurationElement(key: "sql_sink_usrs")
    private(set) var sqlSinkUSRs: Set<String> = []
}
