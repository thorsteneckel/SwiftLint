import SwiftLintCore

@AutoConfigParser
struct BusinessBitwiseOperationConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "business_functions")
    private(set) var businessFunctions = Set<String>()
}
