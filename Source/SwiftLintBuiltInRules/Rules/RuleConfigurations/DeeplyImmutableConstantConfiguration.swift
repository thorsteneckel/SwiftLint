import SwiftLintCore

@AutoConfigParser
struct DeeplyImmutableConstantConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning

    @ConfigurationElement(key: "symbols")
    private(set) var symbols: Set<String> = []
}
