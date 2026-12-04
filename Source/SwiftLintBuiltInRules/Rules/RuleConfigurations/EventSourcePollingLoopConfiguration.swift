import SwiftLintCore

@AutoConfigParser
struct EventSourcePollingLoopConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "event_sources")
    private(set) var eventSources = ConfiguredSymbolAlternatives<Parent>()
}
