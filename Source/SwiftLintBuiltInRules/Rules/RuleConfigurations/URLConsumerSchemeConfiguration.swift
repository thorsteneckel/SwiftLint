import SwiftLintCore

@AutoConfigParser
struct URLConsumerSchemeConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "network_schemes")
    private(set) var networkSchemes = Set<String>()
    @ConfigurationElement(key: "application_schemes")
    private(set) var applicationSchemes = Set<String>()
    @ConfigurationElement(key: "data_schemes")
    private(set) var dataSchemes = Set<String>()
}
