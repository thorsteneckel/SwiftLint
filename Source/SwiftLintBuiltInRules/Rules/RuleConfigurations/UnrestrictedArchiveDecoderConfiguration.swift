import SwiftLintCore

@AutoConfigParser
struct UnrestrictedArchiveDecoderConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "external_data_inputs")
    private(set) var externalDataInputs = Set<String>()
    @ConfigurationElement(key: "local_migration_usrs")
    private(set) var localMigrationUSRs = Set<String>()

    func validate() throws(Issue) {
        guard localMigrationUSRs.allSatisfy({
            ($0.hasPrefix("s:") || $0.hasPrefix("c:")) && $0.count > 2 && !$0.contains(where: \.isWhitespace)
        }) else { throw Issue.invalidConfiguration(ruleID: Parent.identifier) }
    }
}
