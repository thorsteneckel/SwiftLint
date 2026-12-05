import SwiftLintCore

@AutoConfigParser
struct RestrictedProcessLaunchConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "consumer_modules")
    private(set) var consumerModules = Set<String>()
    @ConfigurationElement(key: "launch_wrappers")
    private(set) var launchWrappers = Set<String>()
    @ConfigurationElement(key: "allowed_callers")
    private(set) var allowedCallers = Set<String>()
    @ConfigurationElement(key: "allowed_executables")
    private(set) var allowedExecutables = Set<String>()
}
