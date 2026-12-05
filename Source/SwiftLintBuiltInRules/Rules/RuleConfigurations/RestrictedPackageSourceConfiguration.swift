import SwiftLintCore

@AutoConfigParser
struct RestrictedPackageSourceConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "source_urls")
    private(set) var sourceURLs = Set<String>()
    @ConfigurationElement(key: "registry_ids")
    private(set) var registryIDs = Set<String>()
    @ConfigurationElement(key: "local_paths")
    private(set) var localPaths = Set<String>()
}
