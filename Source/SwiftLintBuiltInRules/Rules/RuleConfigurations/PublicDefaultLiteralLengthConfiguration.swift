import SwiftLintCore

@AutoConfigParser
struct PublicDefaultLiteralLengthConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "library_modules")
    private(set) var libraryModules = Set<String>()
    @ConfigurationElement(key: "maximum_source_bytes")
    private(set) var maximumSourceBytes = 0
    @ConfigurationElement(key: "maximum_source_characters")
    private(set) var maximumSourceCharacters = 0
}
