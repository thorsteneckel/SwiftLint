import SwiftLintCore

@AutoConfigParser
struct ExponentialNotationStyleConfiguration: SeverityBasedRuleConfiguration {
    @AcceptableByConfigurationElement
    enum Style: String {
        case scientific
        case engineering
        case integral
    }

    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "style")
    private(set) var style: Style = .scientific
}
