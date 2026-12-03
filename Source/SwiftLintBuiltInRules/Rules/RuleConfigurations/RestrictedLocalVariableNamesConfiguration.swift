import SwiftLintCore

@AutoConfigParser
struct RestrictedLocalVariableNamesConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "restricted_names")
    private(set) var restrictedNames: [String] = []
}
