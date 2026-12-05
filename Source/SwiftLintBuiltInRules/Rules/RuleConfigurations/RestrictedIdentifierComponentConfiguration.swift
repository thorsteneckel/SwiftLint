import SwiftLintCore

@AutoConfigParser  // swiftlint:disable:next type_name
struct RestrictedIdentifierComponentConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "terms")
    private(set) var terms = Set<String>()
    @ConfigurationElement(key: "case_sensitive")
    private(set) var caseSensitive = false
    @ConfigurationElement(key: "migrating_symbols")
    private(set) var migratingSymbols = Set<String>()
}
