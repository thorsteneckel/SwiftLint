import SwiftLintCore

@AutoConfigParser
struct XMLTreeReaderPolicyConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "untrusted_inputs")
    private(set) var untrustedInputs = Set<String>()
    @ConfigurationElement(key: "tree_writer_usrs")
    private(set) var treeWriterUSRs = Set<String>()

    func validate() throws(Issue) {
        guard treeWriterUSRs.allSatisfy({
            ($0.hasPrefix("s:") || $0.hasPrefix("c:")) && $0.count > 2 && !$0.contains(where: \.isWhitespace)
        }) else { throw Issue.invalidConfiguration(ruleID: Parent.identifier) }
    }
}
