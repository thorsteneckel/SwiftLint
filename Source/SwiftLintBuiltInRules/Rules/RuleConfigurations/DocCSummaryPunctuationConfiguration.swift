import SwiftLintCore

@AutoConfigParser
struct DocCSummaryPunctuationConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "allowed_endings")
    private(set) var allowedEndings = Set(["."])
}
