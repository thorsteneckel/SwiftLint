import SwiftLintCore

@AutoConfigParser
struct RawQueryFragmentConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "fragment_parameters")
    private(set) var fragmentParameters = [ConfiguredInputParameter]()
    @ConfigurationElement(key: "allowed_fragments")
    private(set) var allowedFragments = Set<String>()
}
