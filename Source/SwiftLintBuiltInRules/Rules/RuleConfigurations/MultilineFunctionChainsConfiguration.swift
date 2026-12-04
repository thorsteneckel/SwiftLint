import SwiftLintCore

@AutoConfigParser
struct MultilineFunctionChainsConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "only_after_multiline_closures")
    private(set) var onlyAfterMultilineClosures = false
}
