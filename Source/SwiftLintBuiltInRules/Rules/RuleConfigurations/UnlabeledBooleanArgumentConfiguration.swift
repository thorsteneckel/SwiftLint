import SwiftLintCore

@AutoConfigParser
struct UnlabeledBooleanArgumentConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)

    @ConfigurationElement(key: "allowed_functions")
    private(set) var allowedFunctions = Set<String>()
}
