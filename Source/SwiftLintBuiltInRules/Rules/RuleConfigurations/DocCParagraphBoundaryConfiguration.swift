import SwiftLintCore

@AutoConfigParser
struct DocCParagraphBoundaryConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "paragraph_starts")
    private(set) var paragraphStarts = Set<String>()
}
