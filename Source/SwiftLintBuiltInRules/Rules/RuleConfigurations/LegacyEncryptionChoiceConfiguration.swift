import SwiftLintCore

@AutoConfigParser
struct LegacyEncryptionChoiceConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "unauthenticated_writer_usrs")
    private(set) var unauthenticatedWriterUSRs = Set<String>()
    @ConfigurationElement(key: "compatibility_usrs")
    private(set) var compatibilityUSRs = Set<String>()

    func validate() throws(Issue) {
        guard CryptoProtectionContext.valid(unauthenticatedWriterUSRs.union(compatibilityUSRs)) else {
            throw Issue.invalidConfiguration(ruleID: Parent.identifier)
        }
    }
}
