import SwiftLintCore

@AutoConfigParser
struct PublicResultDocumentationConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "external_symbol_pages")
    private(set) var externalSymbolPages = Set<String>()
    @ConfigurationElement(key: "shared_overload_families")
    private(set) var sharedOverloadFamilies = Set<String>()
}
