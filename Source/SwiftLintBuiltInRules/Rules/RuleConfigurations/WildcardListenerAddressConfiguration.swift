import SwiftLintCore

@AutoConfigParser
struct WildcardListenerAddressConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "public_listener_factories")
    private(set) var publicListenerFactories = Set<String>()
}
