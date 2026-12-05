import SwiftLintCore

@AutoConfigParser
struct PlainStringConcatenationConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(
        key: "plain_text_functions",
        documentation: "Module-qualified symbol paths or USRs of project functions that return ordinary text."
    )
    private(set) var plainTextFunctions = Set<String>()
}
