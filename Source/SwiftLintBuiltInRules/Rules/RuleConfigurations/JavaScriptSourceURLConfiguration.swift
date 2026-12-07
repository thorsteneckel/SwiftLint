import SwiftLintCore

@AutoConfigParser
struct JavaScriptSourceURLConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "script_loader_usrs")
    private(set) var scriptLoaderUSRs: Set<String> = []
}
