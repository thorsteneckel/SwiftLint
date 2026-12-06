import SwiftLintCore

@AutoConfigParser
struct StatementAfterOpeningBraceConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "check_conditionals")
    private(set) var checkConditionals = true
    @ConfigurationElement(key: "check_loops")
    private(set) var checkLoops = true
    @ConfigurationElement(key: "check_functions")
    private(set) var checkFunctions = true
    @ConfigurationElement(key: "allow_compact_functions")
    private(set) var allowCompactFunctions = false
    @ConfigurationElement(key: "check_closures")
    private(set) var checkClosures = false
    @ConfigurationElement(key: "allow_compact_guard")
    private(set) var allowCompactGuard = true
    @ConfigurationElement(key: "allow_compact_closures")
    private(set) var allowCompactClosures = true
    @ConfigurationElement(key: "ignore_conditional_returns")
    private(set) var ignoreConditionalReturns = false
}
