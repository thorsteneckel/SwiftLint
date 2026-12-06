import SwiftLintCore

@AutoConfigParser
struct LoggerIdentityConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "target_modules")
    private(set) var targetModules = [String]()
    @ConfigurationElement(key: "allowed_subsystems")
    private(set) var allowedSubsystems = [String]()
    @ConfigurationElement(key: "allowed_categories")
    private(set) var allowedCategories = [String]()
    @ConfigurationElement(key: "approved_factory_usrs")
    private(set) var approvedFactoryUSRs = [String]()
}
