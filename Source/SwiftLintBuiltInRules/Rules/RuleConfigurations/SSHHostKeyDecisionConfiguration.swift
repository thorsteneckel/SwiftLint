import SwiftLintCore

@AutoConfigParser
struct SSHHostKeyDecisionConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "test_validator_usrs")
    private(set) var testValidatorUSRs = Set<String>()

    func validate() throws(Issue) {
        guard testValidatorUSRs.allSatisfy({
            $0.hasPrefix("s:") && $0.count > 2 && !$0.contains(where: \.isWhitespace)
        })
        else { throw Issue.invalidConfiguration(ruleID: Parent.identifier) }
    }
}
