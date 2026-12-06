import SwiftLintCore

@AutoConfigParser
struct DynamicJavaScriptEvaluationConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "source_parameter_usrs")
    private(set) var sourceParameterUSRs = Set<String>()
}
