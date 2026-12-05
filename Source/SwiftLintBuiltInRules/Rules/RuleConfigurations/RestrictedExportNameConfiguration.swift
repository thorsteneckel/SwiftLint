import SwiftLintCore

@AutoConfigParser
struct RestrictedExportNameConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "names")
    private(set) var names = ConfiguredSymbolAlternatives<Parent>()
    @ConfigurationElement(key: "released_symbols")
    private(set) var releasedSymbols = Set<String>()
}
