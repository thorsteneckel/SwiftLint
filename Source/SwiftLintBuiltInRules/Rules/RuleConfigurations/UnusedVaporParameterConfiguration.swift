import SwiftLintCore

@AutoConfigParser
struct UnusedVaporParameterConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "complete_registration_usrs")
    private(set) var completeRegistrationUSRs = [String]()
    @ConfigurationElement(key: "vapor_get_usrs")
    private(set) var vaporGetUSRs = [String]()
    @ConfigurationElement(key: "vapor_grouped_usrs")
    private(set) var vaporGroupedUSRs = [String]()
    @ConfigurationElement(key: "intentional_parameters")
    private(set) var intentionalParameters = [String]()
}
