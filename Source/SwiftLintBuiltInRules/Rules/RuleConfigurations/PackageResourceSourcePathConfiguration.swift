import SwiftLintCore

@AutoConfigParser
struct PackageResourceSourcePathConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "include_executable_targets")
    private(set) var includeExecutableTargets = false
}
