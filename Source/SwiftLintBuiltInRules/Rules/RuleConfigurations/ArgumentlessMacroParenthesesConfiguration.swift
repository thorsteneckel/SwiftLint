import SwiftLintCore

@AutoConfigParser  // swiftlint:disable:next type_name
struct ArgumentlessMacroParenthesesConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "prefer_parentheses")
    private(set) var preferParentheses = false
}
