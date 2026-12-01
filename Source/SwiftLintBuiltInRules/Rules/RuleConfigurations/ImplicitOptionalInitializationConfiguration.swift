import SwiftLintCore

@AutoConfigParser  // swiftlint:disable:next type_name
struct ImplicitOptionalInitializationConfiguration: SeverityBasedRuleConfiguration {
    @AcceptableByConfigurationElement
    enum Style: String {
        case always
        case never
    }

    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "style")
    private(set) var style: Style = .always
    @ConfigurationElement(key: "ignore_attributes")
    private(set) var ignoreAttributes = Set<String>()
}
