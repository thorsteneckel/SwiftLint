import SwiftLintCore

@AutoConfigParser
struct MultilineCommaPlacementConfiguration: SeverityBasedRuleConfiguration {
    @AcceptableByConfigurationElement
    enum Position: String {
        case trailing
        case leading
    }

    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "position")
    private(set) var position = Position.trailing
}
