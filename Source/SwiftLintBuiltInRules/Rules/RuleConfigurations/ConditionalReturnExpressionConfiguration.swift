import SwiftLintCore

@AutoConfigParser
struct ConditionalReturnExpressionConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(
        key: "max_ternary_length",
        documentation: "Maximum length of the returned ternary expression, including return. Zero always prefers if.",
        postprocessor: {
            if $0 < 0 {
                Issue.invalidConfiguration(ruleID: Parent.identifier).print()
                $0 = 80
            }
        }
    )
    private(set) var maxTernaryLength = 80
}
