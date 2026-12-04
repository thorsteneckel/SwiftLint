import SwiftLintCore

@AutoConfigParser
struct FormatArgumentPositioningConfiguration: SeverityBasedRuleConfiguration {
    @AcceptableByConfigurationElement
    enum Style: String {
        case consistent
        case numbered
        case sequential
    }

    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "style")
    private(set) var style: Style = .consistent
}
