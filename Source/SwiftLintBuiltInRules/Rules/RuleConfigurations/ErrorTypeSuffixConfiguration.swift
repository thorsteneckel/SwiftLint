import SwiftLintCore

@AutoConfigParser
struct ErrorTypeSuffixConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)

    @ConfigurationElement(key: "suffixes")
    private(set) var suffixes: Set<String> = ["Error"]

    @ConfigurationElement(key: "excluded_names")
    private(set) var excludedNames = Set<String>()

    @ConfigurationElement(key: "include_public")
    private(set) var includePublic = false
}
