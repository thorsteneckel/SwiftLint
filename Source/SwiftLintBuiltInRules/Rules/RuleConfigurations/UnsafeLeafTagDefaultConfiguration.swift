import SwiftLintCore

@AutoConfigParser
struct UnsafeLeafTagDefaultConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "html_default_registered_tag_usrs")
    private(set) var htmlDefaultRegisteredTagUSRs = [String]()
    @ConfigurationElement(key: "production_registration_usrs")
    private(set) var productionRegistrationUSRs = [String]()
}
