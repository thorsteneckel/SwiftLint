import SwiftLintCore

@AutoConfigParser
struct EmptyPublicDocBlockConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "external_symbol_pages")
    private(set) var externalSymbolPages = Set<String>()
}
