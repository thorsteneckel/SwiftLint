import SwiftLintCore

@AutoConfigParser
struct ExternalPublicExtensionConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "allowed_modules")
    private(set) var allowedModules = Set<String>()
    @ConfigurationElement(key: "allowed_owner_modules")
    private(set) var allowedOwnerModules = Set<String>()
}
