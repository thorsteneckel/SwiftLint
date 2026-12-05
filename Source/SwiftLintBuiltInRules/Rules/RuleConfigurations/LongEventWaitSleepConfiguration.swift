import SwiftLintCore

@AutoConfigParser
struct LongEventWaitSleepConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<LongEventWaitSleepRule>(.warning)
    @ConfigurationElement(key: "event_wait_functions")
    private(set) var eventWaitFunctions = Set<String>()
    @ConfigurationElement(key: "minimum_seconds")
    private(set) var minimumSeconds = 86_400
}
