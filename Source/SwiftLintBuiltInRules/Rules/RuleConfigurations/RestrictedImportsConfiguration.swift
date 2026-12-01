import SwiftLintCore

@AutoConfigParser
struct RestrictedImportsConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "restricted_modules")
    private(set) var restrictedModules = [String]()
    @ConfigurationElement(key: "restricted_imports")
    private(set) var restrictedImports = [String]()
    @ConfigurationElement(key: "allowed_imports")
    private(set) var allowedImports = [String]()
    @ConfigurationElement(key: "allow_testable_imports")
    private(set) var allowTestableImports = false
    @ConfigurationElement(key: "true_conditions")
    private(set) var trueConditions = [String]()
    @ConfigurationElement(key: "false_conditions")
    private(set) var falseConditions = [String]()
}
