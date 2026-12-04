import SwiftLintCore

@AutoConfigParser
struct DocCSetextHeadingConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "setext_sections")
    private(set) var setextSections = Set<String>()
}
