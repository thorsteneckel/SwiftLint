import SwiftLintCore

@AutoConfigParser
struct PackageDependencyRationaleConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "review_urls")
    private(set) var reviewURLs = Set<String>()
}
