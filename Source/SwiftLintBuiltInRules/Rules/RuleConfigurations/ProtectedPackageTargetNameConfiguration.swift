import SwiftLintCore

@AutoConfigParser
struct ProtectedPackageTargetNameConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "protected_modules")
    private(set) var protectedModules = Set<String>()
}
