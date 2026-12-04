import SwiftLintCore

@AutoConfigParser
struct BlockingCallConfiguration<Parent: RestrictedSymbolRule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "additional_calls")
    private(set) var additionalCalls = ConfiguredSymbolAlternatives<Parent>()
    @ConfigurationElement(key: "dedicated_executors")
    private(set) var dedicatedExecutors = Set<String>()
}
