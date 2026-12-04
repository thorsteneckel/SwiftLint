import SwiftLintCore

@AutoConfigParser
struct ShadowedStandardLibraryNameConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning

    /// A small project-owned mapping of Swift.Name to the reason consumers need to keep that name unambiguous.
    @ConfigurationElement(key: "names")
    private(set) var names = ConfiguredSymbolAlternatives<Parent>()
}
