import SwiftLintCore

@AutoConfigParser
struct WeakProtectionDigestConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "integrity_creation_usrs")
    private(set) var integrityCreationUSRs = Set<String>()
    @ConfigurationElement(key: "compatibility_usrs")
    private(set) var compatibilityUSRs = Set<String>()

    func validate() throws(Issue) {
        guard CryptoProtectionContext.valid(integrityCreationUSRs.union(compatibilityUSRs)) else {
            throw Issue.invalidConfiguration(ruleID: Parent.identifier)
        }
    }
}
