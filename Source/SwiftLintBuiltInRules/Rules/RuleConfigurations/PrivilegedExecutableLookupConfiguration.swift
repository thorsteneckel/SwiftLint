import SwiftLintCore

@AutoConfigParser
struct PrivilegedExecutableLookupConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "privileged_functions")
    private(set) var privilegedFunctions = Set<String>()
    @ConfigurationElement(key: "privileged_modules")
    private(set) var privilegedModules = Set<String>()
}
