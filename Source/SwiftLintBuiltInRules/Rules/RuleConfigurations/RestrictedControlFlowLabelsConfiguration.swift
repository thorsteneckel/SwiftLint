import SwiftLintCore

@AutoConfigParser
struct RestrictedControlFlowLabelsConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "allow_loop_labels")
    private(set) var allowLoopLabels = false
    @ConfigurationElement(key: "allow_switch_labels")
    private(set) var allowSwitchLabels = false
}
