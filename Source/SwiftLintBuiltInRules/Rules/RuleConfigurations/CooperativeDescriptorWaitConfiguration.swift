import SwiftLintCore

@AutoConfigParser
struct CooperativeDescriptorWaitConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<CooperativeDescriptorWaitRule>(.warning)
    @ConfigurationElement(key: "dedicated_executors")
    private(set) var dedicatedExecutors = Set<String>()
}
