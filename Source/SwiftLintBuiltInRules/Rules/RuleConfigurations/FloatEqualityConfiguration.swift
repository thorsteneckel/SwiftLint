import SwiftLintCore

@AutoConfigParser
struct FloatEqualityConfiguration<Parent: Rule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "check_fractional_literals")
    private(set) var checkFractionalLiterals = false
}
