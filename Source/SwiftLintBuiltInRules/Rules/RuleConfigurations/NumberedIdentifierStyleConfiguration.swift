import SwiftLintCore

@AutoConfigParser
struct NumberedIdentifierStyleConfiguration: SeverityBasedRuleConfiguration {
    @AcceptableByConfigurationElement
    enum NumberStyle: String {
        case normalcase
        case snakeCase = "snake_case"
        case nonInteger = "non_integer"
    }

    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "enforced_style")
    private(set) var enforcedStyle: NumberStyle = .normalcase
    @ConfigurationElement(key: "allowed_identifiers")
    private(set) var allowedIdentifiers: Set<String> = []
    @ConfigurationElement(key: "check_methods")
    private(set) var checkMethods = true
}
