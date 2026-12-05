import SwiftLintCore

@AutoConfigParser
struct HardcodedTemporaryPathConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<HardcodedTemporaryPathRule>(.warning)
    @ConfigurationElement(key: "allowed_paths")
    private(set) var allowedPaths = Set<String>()
}
