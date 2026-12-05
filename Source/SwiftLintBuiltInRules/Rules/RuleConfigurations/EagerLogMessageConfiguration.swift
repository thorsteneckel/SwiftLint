import SwiftLintCore

@AutoConfigParser
struct EagerLogMessageConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "deferable_functions")
    private(set) var deferableFunctions = Set<String>()
}
