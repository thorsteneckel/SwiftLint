import SwiftLintCore

@AutoConfigParser
struct RedundantModuleQualifierConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)

    @ConfigurationElement(key: "modules")
    private(set) var modules: Set<String> = ["Swift"]

    @ConfigurationElement(key: "excluded_symbols")
    private(set) var excludedSymbols = Set<String>()
}
