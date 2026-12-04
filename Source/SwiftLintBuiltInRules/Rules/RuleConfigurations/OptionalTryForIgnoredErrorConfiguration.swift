import SwiftLintCore

@AutoConfigParser
struct OptionalTryForIgnoredErrorConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)

    @ConfigurationElement(key: "intent_comments")
    private(set) var intentComments: Set<String> = ["best effort", "intentionally ignored"]
}
