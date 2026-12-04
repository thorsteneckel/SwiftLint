import SwiftLintCore

@AutoConfigParser
struct DocumentedErrorExpectationConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "documented_operations")
    private(set) var documentedOperations = Set<String>()
}
