import SwiftLintCore

@AutoConfigParser
struct MacroParenthesesConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "prefer_parentheses")
    private(set) var preferParentheses = false

    typealias Parent = ArgumentlessMacroParenthesesRule
}
