import SwiftLintCore

@AutoConfigParser
struct XMLInputConfiguration<Parent: Rule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "untrusted_inputs")
    private(set) var untrustedInputs = Set<String>()
}
