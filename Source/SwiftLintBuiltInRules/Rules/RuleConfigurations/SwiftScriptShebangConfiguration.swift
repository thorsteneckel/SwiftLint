import SwiftLintCore

@AutoConfigParser
struct SwiftScriptShebangConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "script_directories")
    private(set) var scriptDirectories = [String]()
    @ConfigurationElement(key: "allowed_launchers")
    private(set) var allowedLaunchers = ["/usr/bin/env swift", "/usr/bin/swift"]
}
