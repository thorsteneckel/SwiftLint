import SwiftLintCore

@AutoConfigParser
struct FilePermissionAPIConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "prefer_typed_chmod")
    private(set) var preferTypedChmod = false
}
