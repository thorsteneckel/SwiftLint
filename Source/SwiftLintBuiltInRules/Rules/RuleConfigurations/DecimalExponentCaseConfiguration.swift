import SwiftLintCore

@AutoConfigParser
struct DecimalExponentCaseConfiguration: SeverityBasedRuleConfiguration {
    @AcceptableByConfigurationElement
    enum ExponentCase: String {
        case lowercase
        case uppercase
    }

    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "exponent_case")
    private(set) var exponentCase: ExponentCase = .lowercase
}
