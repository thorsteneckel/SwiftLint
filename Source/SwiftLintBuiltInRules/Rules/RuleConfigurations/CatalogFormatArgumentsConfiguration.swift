import SwiftLintCore

@AutoConfigParser
struct CatalogFormatArgumentsConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "catalogs")
    private(set) var catalogs = Set<String>()
}
