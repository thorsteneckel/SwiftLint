import SwiftLintCore

@AutoConfigParser  // swiftlint:disable:next type_name
struct BinaryOperatorParameterNamesConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "excluded_operators")
    private(set) var excludedOperators: Set<String> = []
}
