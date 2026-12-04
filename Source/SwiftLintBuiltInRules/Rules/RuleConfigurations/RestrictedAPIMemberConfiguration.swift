import SwiftLintCore

@AutoConfigParser
struct RestrictedAPIMemberConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "members")
    private(set) var members = ConfiguredSymbolAlternatives<Parent>()
}
