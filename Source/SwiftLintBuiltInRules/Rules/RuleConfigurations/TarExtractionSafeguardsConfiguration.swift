import SwiftLintCore

@AutoConfigParser
struct TarExtractionSafeguardsConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "archive_modules")
    private(set) var archiveModules: Set<String> = ["CArchive"]
    @ConfigurationElement(key: "untrusted_tar_functions")
    private(set) var untrustedTarFunctions = Set<String>()
}
