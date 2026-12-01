import SwiftLintCore

@AutoConfigParser
struct EmptySourceFileConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "allow_comment_only")
    private(set) var allowCommentOnly = true
    @ConfigurationElement(key: "allow_directive_only")
    private(set) var allowDirectiveOnly = true
}
