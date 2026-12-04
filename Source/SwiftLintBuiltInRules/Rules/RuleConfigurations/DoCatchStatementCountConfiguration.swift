import SwiftLintCore

@AutoConfigParser
struct DoCatchStatementCountConfiguration: RuleConfiguration {
    @ConfigurationElement(inline: true)
    private(set) var severityConfiguration = SeverityLevelsConfiguration<Parent>(warning: 5)
    @ConfigurationElement(key: "only_throwing")
    private(set) var onlyThrowing = false
}
