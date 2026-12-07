import SwiftLintCore

@AutoConfigParser
struct ExternalYamsConstructorConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "external_source_usrs")
    private(set) var externalSourceUSRs: Set<String> = []
    @ConfigurationElement(key: "effectful_constructor_usrs")
    private(set) var effectfulConstructorUSRs: Set<String> = []
    @ConfigurationElement(key: "effect_sink_usrs")
    private(set) var effectSinkUSRs: Set<String> = []
    @ConfigurationElement(key: "effectful_tags")
    private(set) var effectfulTags: Set<String> = []
}
