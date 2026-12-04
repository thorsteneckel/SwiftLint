import SwiftLintCore

@AutoConfigParser
struct DeploymentIPAddressConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "allowed_addresses")
    private(set) var allowedAddresses = Set<String>()
}
