import SwiftLintCore

@AutoConfigParser
struct NetSNMPModuleConfiguration<Parent: Rule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "client_modules")
    private(set) var clientModules = Set<String>()
}
