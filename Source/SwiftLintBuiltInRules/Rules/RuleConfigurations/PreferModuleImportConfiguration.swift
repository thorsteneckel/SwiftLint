import SwiftLintCore

@AutoConfigParser
struct PreferModuleImportConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "modules")
    private(set) var modules = [String]()
}
