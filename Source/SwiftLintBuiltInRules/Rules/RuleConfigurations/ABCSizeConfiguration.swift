import SwiftLintCore

@AutoConfigParser
struct ABCSizeConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "maximum_size")
    private(set) var maximumSize: Int?

    func validate() throws(Issue) {
        if let maximumSize, maximumSize < 0 {
            throw Issue.invalidConfiguration(ruleID: Parent.identifier)
        }
    }
}
