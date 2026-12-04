import SwiftLintCore

@AutoConfigParser
struct DocCIndentedSectionHeadingConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<DocCIndentedSectionHeadingRule>(.warning)
    @ConfigurationElement(key: "expected_sections")
    private(set) var expectedSections = Set<String>()
}
