import SwiftLintCore

@AutoConfigParser
struct VaporErrorDisclosureConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "production_registration_usrs")
    private(set) var productionRegistrationUSRs = [String]()
    @ConfigurationElement(key: "error_parameter_usrs")
    private(set) var errorParameterUSRs = [String]()
}
