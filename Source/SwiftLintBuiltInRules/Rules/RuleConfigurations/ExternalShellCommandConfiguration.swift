import SwiftLintCore

@AutoConfigParser
struct ExternalShellCommandConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "external_parameters")
    private(set) var externalParameters = [ConfiguredInputParameter]()
}
