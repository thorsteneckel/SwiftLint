import SwiftLintCore

@AutoConfigParser
struct ForwardedLogSourceLocationConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "forwarding_wrappers")
    private(set) var forwardingWrappers = Set<String>()
    @ConfigurationElement(key: "logging_functions")
    private(set) var loggingFunctions = Set<String>()
}
