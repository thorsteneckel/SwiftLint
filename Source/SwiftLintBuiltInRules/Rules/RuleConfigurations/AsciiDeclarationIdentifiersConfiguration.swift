import SwiftLintCore

@AutoConfigParser
struct AsciiDeclarationIdentifiersConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "allowed_identifiers")
    private(set) var allowedIdentifiers: [String] = []
    @ConfigurationElement(key: "check_imports")
    private(set) var checkImports = true
}
