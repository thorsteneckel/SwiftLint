import SwiftLintCore

@AutoConfigParser
struct PackageReleaseRequirementConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<PackageReleaseRequirementRule>(.warning)
    @ConfigurationElement(key: "allow_pinned_revisions")
    private(set) var allowPinnedRevisions = false
}
